import Foundation

enum MediaDownloaderError: LocalizedError {
    case missingTool(String)
    case processFailed(String)
    case missingOutputFile

    var errorDescription: String? {
        switch self {
        case .missingTool(let tool):
            return "\(tool) was not found in PATH."
        case .processFailed(let message):
            return message.isEmpty ? "Download failed." : message
        case .missingOutputFile:
            return "Download finished but no output file was found."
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

        let startDate = Date()
        let arguments = [
            "yt-dlp",
            "--no-playlist",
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
