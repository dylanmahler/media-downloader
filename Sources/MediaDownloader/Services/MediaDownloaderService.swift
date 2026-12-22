import Foundation

enum MediaDownloaderError: LocalizedError {
    case missingTool(String)
    case processFailed(String)
    case missingOutputFile
    case instagramLogin
    case nothingToDownload

    var errorDescription: String? {
        switch self {
        case .missingTool(let tool):
            return "\(tool) was not found in PATH."
        case .processFailed(let message):
            return message.isEmpty ? "Download failed." : message
        case .missingOutputFile:
            return "Download finished but no output file was found."
        case .instagramLogin:
            return "Instagram needs a login for this post."
        case .nothingToDownload:
            return "This post has no photos or videos to download."
        }
    }
}

actor MediaDownloaderService {
    private let fileManager = FileManager.default

    func download(
        sourceURL: String,
        destinationFolder: URL,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> DownloadResult {
        try await requireTool("yt-dlp")
        try await requireTool("ffmpeg")
        try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

        // Instagram posts can be photos or carousels, which yt-dlp lists but won't download.
        if Self.isInstagramPost(sourceURL) {
            let post = try await probeInstagramPost(sourceURL)
            if post.items != [.video(index: 1)] {
                return try await downloadPost(post, sourceURL: sourceURL, destinationFolder: destinationFolder, onProgress: onProgress)
            }
        }
        // X serves photos outside yt-dlp's reach; its public embed data lists them.
        if let tweetID = Self.tweetID(sourceURL), let post = await probeTweet(tweetID, sourceURL: sourceURL), post.hasPhotos {
            return try await downloadPost(post, sourceURL: sourceURL, destinationFolder: destinationFolder, onProgress: onProgress)
        }
        // yt-dlp doesn't know Cosmos; its element pages name the original file.
        if let elementID = Self.cosmosElementID(sourceURL) {
            return try await downloadCosmosElement(elementID, destinationFolder: destinationFolder, onProgress: onProgress)
        }
        do {
            return try await downloadMedia(sourceURL: sourceURL, destinationFolder: destinationFolder, onProgress: onProgress)
        } catch MediaDownloaderError.processFailed(let message) where Self.tweetID(sourceURL) != nil && message.contains("No video could be found") {
            throw MediaDownloaderError.nothingToDownload
        }
    }

    /// The ordinary yt-dlp download; `playlistItem` picks one item out of a carousel.
    private func downloadMedia(
        sourceURL: String,
        destinationFolder: URL,
        playlistItem: Int? = nil,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadResult {
        let startDate = Date()
        let playlist = playlistItem.map { ["--yes-playlist", "--playlist-items", String($0)] } ?? ["--no-playlist"]
        let arguments = ["yt-dlp"] + playlist + [
            // --print implies quiet mode; --progress keeps the progress lines, one per line.
            "--progress",
            "--newline",
            "--progress-template", "download:\(Self.progressPrefix)%(progress._percent_str)s",
            "--restrict-filenames",
            "--merge-output-format", "mp4",
            // Audio-only downloads arrive as .m4a; keep them as they are instead of re-encoding to MP4.
            "--recode-video", Self.recodeRule,
            "-S", "vcodec:h264,acodec:aac,ext:mp4:m4a",
            "--paths", destinationFolder.path,
            "--output", "%(title).180B [%(id)s].%(ext)s",
            "--print", "after_move:%(filepath)s",
            "--print", "after_move:\(Self.metadataPrefix)%(extractor_key)s\t%(url,formats.-1.url,webpage_url)s",
            "--print", "after_move:\(Self.videoCodecPrefix)%(vcodec)s",
            "--print", "after_move:\(Self.audioTagsPrefix)%(.{title,artist,uploader,creator,album,genre,upload_date,thumbnail})j",
            "--print", "after_move:%(title)s",
            sourceURL
        ]

        let output = try await runProcess(executable: "/usr/bin/env", arguments: arguments) { line in
            if let fraction = Self.progressFraction(line: line) {
                onProgress(fraction)
            }
        }
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix(Self.progressPrefix) }

        let filePath = lines.first(where: { $0.hasPrefix("/") && fileManager.fileExists(atPath: $0) })
        let fileURL = try filePath.map(URL.init(fileURLWithPath:)) ?? newestMediaFile(in: destinationFolder, after: startDate)
        let title = lines.last(where: {
            !$0.hasPrefix("/") && !$0.hasPrefix(Self.metadataPrefix)
                && !$0.hasPrefix(Self.videoCodecPrefix) && !$0.hasPrefix(Self.audioTagsPrefix)
        }) ?? fileURL.deletingPathExtension().lastPathComponent
        let isAnimatedGIF = lines
            .first(where: { $0.hasPrefix(Self.metadataPrefix) })
            .map { Self.isAnimatedGIF(metadataLine: $0) } ?? false
        let isAudioOnly = lines
            .first(where: { $0.hasPrefix(Self.videoCodecPrefix) })
            .map { Self.isAudioOnly(videoCodecLine: $0) } ?? false

        if isAudioOnly {
            let tags = lines
                .first(where: { $0.hasPrefix(Self.audioTagsPrefix) })
                .flatMap { Self.audioTags(line: $0) } ?? AudioTags(title: title)
            let audio = try await extractAudio(from: fileURL, tags: tags)
            return DownloadResult(fileURL: audio.m4a, title: title, artworkURL: audio.artwork)
        }

        return DownloadResult(fileURL: fileURL, title: title, isAnimatedGIF: isAnimatedGIF)
    }

    // MARK: Instagram posts

    struct MediaPost: Equatable {
        enum Item: Equatable {
            case photo(URL)
            /// 1-based position in the post, as yt-dlp's --playlist-items counts.
            case video(index: Int)
        }

        let id: String
        let title: String
        let uploader: String?
        let items: [Item]

        var hasPhotos: Bool { items.contains { if case .photo = $0 { return true } else { return false } } }

        /// Files are named after the account and the post, e.g. "maohiregion_DU7OUGyiNxu_2.jpg".
        var baseName: String {
            let raw = [uploader, id].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "_")
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-."))
            return String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        }
    }

    // MARK: X posts

    /// The status id of an x.com or twitter.com post link.
    nonisolated static func tweetID(_ url: String) -> String? {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              var host = components.host?.lowercased() else { return nil }
        for prefix in ["www.", "mobile."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        guard host == "x.com" || host == "twitter.com" else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[1] == "status", parts[2].allSatisfy(\.isNumber) else { return nil }
        return parts[2]
    }

    private struct TweetData: Decodable {
        struct User: Decodable { let screen_name: String? }
        struct Media: Decodable { let type: String?; let media_url_https: String? }
        let __typename: String?
        let id_str: String?
        let text: String?
        let user: User?
        let mediaDetails: [Media]?
    }

    /// Reads X's public embed data: photos at their original size, and videos and GIFs by their position
    /// among the post's videos, which is how yt-dlp numbers them.
    nonisolated static func tweetPost(json: Data) -> MediaPost? {
        guard let tweet = try? JSONDecoder().decode(TweetData.self, from: json), tweet.__typename == "Tweet",
              let id = tweet.id_str else { return nil }
        var videos = 0
        let items = (tweet.mediaDetails ?? []).compactMap { media -> MediaPost.Item? in
            if media.type == "photo" {
                return media.media_url_https.flatMap(URL.init(string:)).flatMap(originalPhotoURL).map(MediaPost.Item.photo)
            }
            videos += 1
            return .video(index: videos)
        }
        return MediaPost(id: id, title: tweet.text ?? "Post", uploader: tweet.user?.screen_name, items: items)
    }

    /// pbs.twimg.com/media/ID.jpg -> pbs.twimg.com/media/ID?format=jpg&name=orig, the full-size original.
    nonisolated static func originalPhotoURL(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        components.path = (components.path as NSString).deletingPathExtension
        components.queryItems = [URLQueryItem(name: "format", value: ext), URLQueryItem(name: "name", value: "orig")]
        return components.url
    }

    /// Best-effort: nil when the post is protected, deleted or has no media, and yt-dlp takes over as before.
    /// Tries X's public embed data first, then the post data yt-dlp fetches (X refused the embed
    /// lookup for every post from Dec 2026).
    private func probeTweet(_ id: String, sourceURL: String) async -> MediaPost? {
        if let post = await probeTweetEmbed(id) { return post }
        return await probeTweetWithYtDlp(id, sourceURL: sourceURL)
    }

    private func probeTweetEmbed(_ id: String) async -> MediaPost? {
        guard let url = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(id)&token=a") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.tweetPost(json: data)
    }

    /// yt-dlp reads the whole post from X's GraphQL API but only keeps videos. `--write-pages` saves
    /// those responses, which list every photo; we read them from a scratch folder.
    private func probeTweetWithYtDlp(_ id: String, sourceURL: String) async -> MediaPost? {
        let folder = fileManager.temporaryDirectory.appendingPathComponent("mdl-tweet-\(UUID().uuidString)")
        guard (try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        defer { try? fileManager.removeItem(at: folder) }
        // yt-dlp exits non-zero on photo-only posts ("No video could be found"), after saving the pages.
        _ = try? await runProcess(
            executable: "/usr/bin/env",
            arguments: ["yt-dlp", "--simulate", "--no-playlist", "--ignore-no-formats-error", "--write-pages", sourceURL],
            currentDirectory: folder
        )
        let pages = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for page in pages {
            if let data = try? Data(contentsOf: page), let post = Self.tweetPost(graphQL: data, id: id) {
                return post
            }
        }
        return nil
    }

    /// Reads a GraphQL response from X (TweetResultByRestId or TweetDetail): the post whose rest_id is `id`,
    /// never a quoted or replied-to post, with its media in order.
    nonisolated static func tweetPost(graphQL data: Data, id: String) -> MediaPost? {
        guard let root = try? JSONSerialization.jsonObject(with: data),
              let tweet = findTweet(in: root, id: id),
              let legacy = tweet["legacy"] as? [String: Any] else { return nil }
        let entities = (legacy["extended_entities"] as? [String: Any]) ?? (legacy["entities"] as? [String: Any])
        let media = (entities?["media"] as? [[String: Any]]) ?? []
        var videos = 0
        let items = media.compactMap { media -> MediaPost.Item? in
            if media["type"] as? String == "photo" {
                return (media["media_url_https"] as? String).flatMap(URL.init(string:)).flatMap(originalPhotoURL)
                    .map(MediaPost.Item.photo)
            }
            videos += 1
            return .video(index: videos)
        }
        guard !items.isEmpty else { return nil }
        let user = ((tweet["core"] as? [String: Any])?["user_results"] as? [String: Any])?["result"] as? [String: Any]
        let screenName = ((user?["core"] as? [String: Any])?["screen_name"] as? String)
            ?? ((user?["legacy"] as? [String: Any])?["screen_name"] as? String)
        return MediaPost(id: id, title: legacy["full_text"] as? String ?? "Post", uploader: screenName, items: items)
    }

    private nonisolated static func findTweet(in value: Any, id: String) -> [String: Any]? {
        if let object = value as? [String: Any] {
            if object["rest_id"] as? String == id, object["legacy"] is [String: Any] { return object }
            for child in object.values { if let found = findTweet(in: child, id: id) { return found } }
        } else if let array = value as? [Any] {
            for child in array { if let found = findTweet(in: child, id: id) { return found } }
        }
        return nil
    }

    // MARK: Cosmos elements

    /// The element id of a cosmos.so/e/ID link. Profiles and collections aren't single images, so they don't count.
    nonisolated static func cosmosElementID(_ url: String) -> String? {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host?.lowercased(), host == "cosmos.so" || host == "www.cosmos.so"
        else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "e", parts[1].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return parts[1]
    }

    struct CosmosElement: Equatable {
        let mediaURL: URL
        let isVideo: Bool
        let title: String
        let uploader: String?
    }

    private struct CosmosPageData: Decodable {
        struct Person: Decodable { let name: String? }
        let type: String
        let contentUrl: String
        let description: String?
        let author: Person?

        enum CodingKeys: String, CodingKey {
            case type = "@type"
            case contentUrl, description, author
        }
    }

    /// Reads the structured data (JSON-LD) in an element page. Its `contentUrl` is the file as Cosmos stores it:
    /// adding a `format` or `w` parameter gets a re-encoded copy. Carousels only list their first image.
    nonisolated static func cosmosElement(html: String) -> CosmosElement? {
        guard let regex = try? NSRegularExpression(
            pattern: #"<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>"#,
            options: [.dotMatchesLineSeparators, .caseInsensitive]
        ) else { return nil }
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range(at: 1), in: html),
                  let page = try? JSONDecoder().decode(CosmosPageData.self, from: Data(html[range].utf8)),
                  ["ImageObject", "VideoObject"].contains(page.type),
                  let url = URL(string: page.contentUrl), url.scheme == "https"
            else { continue }
            // Names inside captions are wrapped in <n> tags.
            let caption = (page.description ?? "")
                .replacingOccurrences(of: "</?n>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let isVideo = page.type == "VideoObject"
            return CosmosElement(
                mediaURL: url,
                isVideo: isVideo,
                title: caption.isEmpty ? (isVideo ? "Cosmos video" : "Cosmos image") : caption,
                uploader: page.author?.name
            )
        }
        return nil
    }

    private func downloadCosmosElement(
        _ id: String,
        destinationFolder: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadResult {
        guard let pageURL = URL(string: "https://www.cosmos.so/e/\(id)") else { throw MediaDownloaderError.nothingToDownload }
        var request = URLRequest(url: pageURL)
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let element = Self.cosmosElement(html: String(decoding: data, as: UTF8.self))
        else {
            throw MediaDownloaderError.processFailed("Couldn't find an image on this Cosmos page. It may be private or deleted.")
        }
        let post = MediaPost(id: id, title: element.title, uploader: element.uploader, items: [.photo(element.mediaURL)])
        if element.isVideo {
            let video = try await downloadMedia(
                sourceURL: element.mediaURL.absoluteString, destinationFolder: destinationFolder, onProgress: onProgress
            )
            // yt-dlp names the file after the CDN's UUID; name it like the images instead.
            let named = destinationFolder.appendingPathComponent(post.baseName)
                .appendingPathExtension(video.fileURL.pathExtension)
            try? fileManager.removeItem(at: named)
            try fileManager.moveItem(at: video.fileURL, to: named)
            return DownloadResult(fileURL: named, title: element.title)
        }
        return try await downloadPost(
            post, sourceURL: pageURL.absoluteString, destinationFolder: destinationFolder, onProgress: onProgress
        )
    }

    nonisolated static func isInstagramPost(_ url: String) -> Bool {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host?.lowercased(), host == "instagram.com" || host.hasSuffix(".instagram.com")
        else { return false }
        let parts = components.path.split(separator: "/")
        return parts.prefix(2).contains("p")
    }

    private struct ProbeEntry: Decodable {
        struct Thumbnail: Decodable { let url: String? }
        struct Format: Decodable { let url: String? }
        let _type: String?
        let id: String?
        let title: String?
        let uploader_id: String?
        let channel: String?
        let formats: [Format]?
        let thumbnail: String?
        let thumbnails: [Thumbnail]?
        let entries: [ProbeEntry?]?
    }

    /// Reads `yt-dlp -J` for a post: each item is a video when yt-dlp found formats for it, otherwise
    /// a photo at its full-size image (yt-dlp's `thumbnail`, the uncropped original).
    nonisolated static func instagramPost(json: Data) -> MediaPost? {
        guard let top = try? JSONDecoder().decode(ProbeEntry.self, from: json) else { return nil }
        let entries = top._type == "playlist" ? (top.entries ?? []).compactMap { $0 } : [top]
        let items = entries.enumerated().compactMap { index, entry -> MediaPost.Item? in
            if entry.formats?.isEmpty == false { return .video(index: index + 1) }
            let image = entry.thumbnail ?? entry.thumbnails?.last(where: { $0.url != nil })?.url
            return image.flatMap(URL.init(string:)).map(MediaPost.Item.photo)
        }
        return MediaPost(
            id: top.id ?? "instagram",
            title: top.title ?? "Instagram post",
            uploader: top.channel ?? top.uploader_id,
            items: items
        )
    }

    /// Instagram answers a logged-out request for a private or age-gated post with one of these.
    nonisolated static func looksLikeInstagramLogin(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["login", "log in", "rate-limit", "cookies", "requested content is not available", "private"]
            .contains { text.contains($0) }
    }

    private func probeInstagramPost(_ sourceURL: String) async throws -> MediaPost {
        let output: String
        do {
            output = try await runProcess(
                executable: "/usr/bin/env",
                arguments: ["yt-dlp", "--ignore-no-formats-error", "--dump-single-json", "--yes-playlist", sourceURL]
            )
        } catch MediaDownloaderError.processFailed(let message) where Self.looksLikeInstagramLogin(message) {
            throw MediaDownloaderError.instagramLogin
        }
        guard let post = Self.instagramPost(json: Data(output.utf8)) else {
            throw MediaDownloaderError.processFailed("Couldn't read this Instagram post.")
        }
        guard !post.items.isEmpty else { throw MediaDownloaderError.nothingToDownload }
        return post
    }

    private func downloadPost(
        _ post: MediaPost,
        sourceURL: String,
        destinationFolder: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadResult {
        let count = Double(post.items.count)
        var files: [URL] = []
        var animatedGIFs: Set<URL> = []
        for (offset, item) in post.items.enumerated() {
            let done = Double(offset)
            switch item {
            case .photo(let imageURL):
                let name = post.items.count == 1 ? post.baseName : "\(post.baseName)_\(offset + 1)"
                files.append(try await savePhoto(imageURL, named: name, in: destinationFolder))
            case .video(let index):
                let video = try await downloadMedia(
                    sourceURL: sourceURL, destinationFolder: destinationFolder, playlistItem: index
                ) { fraction in onProgress((done + fraction) / count) }
                files.append(video.fileURL)
                if video.isAnimatedGIF { animatedGIFs.insert(video.fileURL) }
            }
            onProgress((done + 1) / count)
        }
        return DownloadResult(fileURL: files[0], title: post.title, files: files, animatedGIFs: animatedGIFs)
    }

    private func savePhoto(_ url: URL, named name: String, in folder: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        // Cosmos re-encodes to AVIF or WebP for clients that ask for them; this gets the original.
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            throw MediaDownloaderError.processFailed("Couldn't download a photo from this post.")
        }
        let ext: String
        switch (response as? HTTPURLResponse)?.mimeType {
        case "image/png": ext = "png"
        case "image/webp": ext = "webp"
        case "image/heic": ext = "heic"
        case "image/avif": ext = "avif"
        case "image/gif": ext = "gif"
        default: ext = "jpg"
        }
        let fileURL = folder.appendingPathComponent(name).appendingPathExtension(ext)
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    nonisolated static let metadataPrefix = "MDL-META:"
    nonisolated static let progressPrefix = "MDL-PROGRESS:"

    /// Reads yt-dlp's percent string (e.g. " 42.3%") from a progress line as 0...1.
    nonisolated static func progressFraction(line: String) -> Double? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(progressPrefix) else { return nil }
        let number = trimmed.dropFirst(progressPrefix.count).filter { $0.isNumber || $0 == "." }
        guard let percent = Double(number) else { return nil }
        return min(max(percent / 100, 0), 1)
    }
    nonisolated static let videoCodecPrefix = "MDL-VCODEC:"

    /// yt-dlp reports `vcodec` as "none" for audio-only sources such as SoundCloud.
    nonisolated static func isAudioOnly(videoCodecLine: String) -> Bool {
        videoCodecLine.dropFirst(videoCodecPrefix.count).lowercased() == "none"
    }

    nonisolated static let audioTagsPrefix = "MDL-AUDIO:"
    nonisolated static let recodeRule = "m4a>m4a/mp4"

    struct AudioTags: Decodable, Equatable {
        var title: String?
        var artist: String?
        var uploader: String?
        var creator: String?
        var album: String?
        var genre: String?
        var upload_date: String?
        var thumbnail: String?

        var artistName: String? { [artist, creator, uploader].compactMap { $0 }.first { !$0.isEmpty } }
        var year: String? { upload_date.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }
        var artworkURL: URL? {
            thumbnail.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
        }
    }

    nonisolated static func audioTags(line: String) -> AudioTags? {
        let json = line.dropFirst(audioTagsPrefix.count)
        return try? JSONDecoder().decode(AudioTags.self, from: Data(json.utf8))
    }

    nonisolated static func metadataArguments(_ tags: AudioTags) -> [String] {
        let pairs: [(String, String?)] = [
            ("title", tags.title),
            ("artist", tags.artistName),
            ("album", tags.album),
            ("genre", tags.genre),
            ("date", tags.year)
        ]
        return pairs.flatMap { key, value -> [String] in
            guard let value, !value.isEmpty else { return [] }
            return ["-metadata", "\(key)=\(value)"]
        }
    }

    private nonisolated static func coverInputArguments(sourceURL: URL, coverURL: URL?) -> [String] {
        var arguments = ["ffmpeg", "-y", "-i", sourceURL.path]
        if let coverURL {
            arguments += ["-i", coverURL.path, "-map", "0:a:0", "-map", "1:v:0", "-c:v", "mjpeg", "-disposition:v:0", "attached_pic"]
        } else {
            arguments += ["-map", "0:a:0"]
        }
        return arguments
    }

    nonisolated static func m4aArguments(
        sourceURL: URL,
        coverURL: URL? = nil,
        tags: AudioTags = AudioTags(),
        outputURL: URL,
        reencode: Bool
    ) -> [String] {
        let codec = reencode ? ["-c:a", "aac", "-b:a", "256k"] : ["-c:a", "copy"]
        return coverInputArguments(sourceURL: sourceURL, coverURL: coverURL)
            + codec + metadataArguments(tags) + ["-movflags", "+faststart", outputURL.path]
    }

    /// yt-dlp wraps audio-only downloads in an MP4 with no picture. Save them as .m4a
    /// instead (the stream itself, not re-encoded), tagged with the track name and artist and with the cover art embedded when there is one.
    private func extractAudio(from sourceURL: URL, tags: AudioTags) async throws -> (m4a: URL, artwork: URL?) {
        let base = sourceURL.deletingPathExtension()
        let m4aURL = base.appendingPathExtension("m4a")
        // The download may already be the .m4a, so tag into a side file and swap it in.
        let taggedURL = base.appendingPathExtension("tagging").appendingPathExtension("m4a")
        let coverURL = await downloadArtwork(tags.artworkURL)

        // Try with artwork first, then without it; copy the AAC stream before falling back to re-encoding.
        let covers: [URL?] = coverURL == nil ? [nil] : [coverURL, nil]
        var m4aDone = false
        var lastError: Error?
        for cover in covers where !m4aDone {
            for reencode in [false, true] where !m4aDone {
                do {
                    _ = try await runProcess(
                        executable: "/usr/bin/env",
                        arguments: Self.m4aArguments(sourceURL: sourceURL, coverURL: cover, tags: tags, outputURL: taggedURL, reencode: reencode)
                    )
                    m4aDone = true
                } catch {
                    lastError = error
                }
            }
        }
        if !m4aDone {
            try? fileManager.removeItem(at: taggedURL)
            if sourceURL.pathExtension.lowercased() == "m4a" {
                return (sourceURL, coverURL)
            }
            throw lastError ?? MediaDownloaderError.missingOutputFile
        }

        try? fileManager.removeItem(at: sourceURL)
        try? fileManager.removeItem(at: m4aURL)
        try fileManager.moveItem(at: taggedURL, to: m4aURL)
        return (m4aURL, coverURL)
    }

    /// Best-effort: saves the cover to a temporary file, or returns nil.
    private func downloadArtwork(_ url: URL?) async -> URL? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            !data.isEmpty
        else {
            return nil
        }

        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        let coverURL = fileManager.temporaryDirectory
            .appendingPathComponent("MediaDownloader-cover-\(UUID().uuidString)")
            .appendingPathExtension(ext)
        return (try? data.write(to: coverURL)) == nil ? nil : coverURL
    }

    /// X serves GIFs as MP4s from `video.twimg.com/tweet_video/…`; real videos use
    /// `ext_tw_video` / `amplify_video`. That path is the most reliable signal yt-dlp exposes.
    nonisolated static func isAnimatedGIF(metadataLine: String) -> Bool {
        let body = metadataLine.dropFirst(metadataPrefix.count)
        let parts = body.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }

        let extractor = parts[0].lowercased()
        let mediaURL = parts[1].lowercased()
        return extractor.hasPrefix("twitter") && mediaURL.contains("/tweet_video/")
    }

    private func requireTool(_ tool: String) async throws {
        _ = try await runProcess(executable: "/usr/bin/env", arguments: ["which", tool])
    }

    private func newestMediaFile(in folder: URL, after date: Date) throws -> URL {
        let extensions = Set(["mp4", "m4v", "mov", "m4a"])
        let files = try fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        let candidates = files.compactMap { url -> (URL, Date)? in
            guard extensions.contains(url.pathExtension.lowercased()) else {
                return nil
            }

            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            guard let modified = values?.contentModificationDate, modified >= date.addingTimeInterval(-2) else {
                return nil
            }

            return (url, modified)
        }

        guard let newest = candidates.max(by: { $0.1 < $1.1 })?.0 else {
            throw MediaDownloaderError.missingOutputFile
        }

        return newest
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()
            let output = ProcessOutputCollector(onLine: onLine)
            let errors = ProcessOutputCollector(onLine: nil)

            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            if let currentDirectory { process.currentDirectoryURL = currentDirectory }
            process.environment = DependencyChecker.processEnvironment
            process.standardOutput = stdout
            process.standardError = stderr

            // Read as data arrives: progress lines can fill a pipe buffer long before yt-dlp exits.
            stdout.fileHandleForReading.readabilityHandler = { output.append($0.availableData) }
            stderr.fileHandleForReading.readabilityHandler = { errors.append($0.availableData) }

            process.terminationHandler = { process in
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                output.append(stdout.fileHandleForReading.readDataToEndOfFile())
                errors.append(stderr.fileHandleForReading.readDataToEndOfFile())

                if process.terminationStatus == 0 {
                    continuation.resume(returning: output.finish())
                } else {
                    continuation.resume(throwing: MediaDownloaderError.processFailed(errors.finish()))
                }
            }

            do {
                try process.run()
            } catch {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

/// Collects a process's output and reports each complete line as it arrives.
final class ProcessOutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var pending = Data()
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)?) {
        self.onLine = onLine
    }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        var lines: [String] = []
        if onLine != nil {
            pending.append(chunk)
            while let newline = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let lineData = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                    lines.append(line)
                }
            }
        }
        lock.unlock()
        lines.forEach { onLine?($0) }
    }

    func finish() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
