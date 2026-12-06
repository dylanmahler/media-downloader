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

    func download(sourceURL: String, destinationFolder: URL) async throws -> DownloadResult {
        try await requireTool("yt-dlp")
        try await requireTool("ffmpeg")
        try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

        let startDate = Date()
        let arguments = [
            "yt-dlp",
            "--no-playlist",
            "--no-progress",
            "--restrict-filenames",
            "--merge-output-format", "mp4",
            "--recode-video", "mp4",
            "-S", "vcodec:h264,acodec:aac,ext:mp4:m4a",
            "--paths", destinationFolder.path,
            "--output", "%(title).180B [%(id)s].%(ext)s",
            "--print", "after_move:%(filepath)s",
            "--print", "after_move:\(Self.metadataPrefix)%(extractor_key)s\t%(url,formats.-1.url,webpage_url)s",
            "--print", "after_move:\(Self.videoCodecPrefix)%(vcodec)s",
            "--print", "after_move:%(title)s",
            sourceURL
        ]

        let output = try await runProcess(executable: "/usr/bin/env", arguments: arguments)
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let filePath = lines.first(where: { $0.hasPrefix("/") && fileManager.fileExists(atPath: $0) })
        let fileURL = try filePath.map(URL.init(fileURLWithPath:)) ?? newestMediaFile(in: destinationFolder, after: startDate)
        let title = lines.last(where: {
            !$0.hasPrefix("/") && !$0.hasPrefix(Self.metadataPrefix) && !$0.hasPrefix(Self.videoCodecPrefix)
        }) ?? fileURL.deletingPathExtension().lastPathComponent
        let isAnimatedGIF = lines
            .first(where: { $0.hasPrefix(Self.metadataPrefix) })
            .map { Self.isAnimatedGIF(metadataLine: $0) } ?? false
        let isAudioOnly = lines
            .first(where: { $0.hasPrefix(Self.videoCodecPrefix) })
            .map { Self.isAudioOnly(videoCodecLine: $0) } ?? false

        if isAudioOnly {
            let audio = try await extractAudio(from: fileURL)
            return DownloadResult(fileURL: audio.m4a, title: title, mp3URL: audio.mp3)
        }

        return DownloadResult(fileURL: fileURL, title: title, isAnimatedGIF: isAnimatedGIF)
    }

    nonisolated static let metadataPrefix = "MDL-META:"
    nonisolated static let videoCodecPrefix = "MDL-VCODEC:"

    /// yt-dlp reports `vcodec` as "none" for audio-only sources such as SoundCloud.
    nonisolated static func isAudioOnly(videoCodecLine: String) -> Bool {
        videoCodecLine.dropFirst(videoCodecPrefix.count).lowercased() == "none"
    }

    nonisolated static func m4aArguments(sourceURL: URL, outputURL: URL, reencode: Bool) -> [String] {
        let codec = reencode ? ["-c:a", "aac", "-b:a", "256k"] : ["-c:a", "copy"]
        return ["ffmpeg", "-y", "-i", sourceURL.path, "-vn"] + codec + ["-movflags", "+faststart", outputURL.path]
    }

    nonisolated static func mp3Arguments(sourceURL: URL, outputURL: URL) -> [String] {
        ["ffmpeg", "-y", "-i", sourceURL.path, "-vn", "-c:a", "libmp3lame", "-q:a", "2", outputURL.path]
    }

    /// yt-dlp wraps audio-only downloads in an MP4 with no picture. Save them as .m4a and .mp3 instead.
    private func extractAudio(from sourceURL: URL) async throws -> (m4a: URL, mp3: URL?) {
        let base = sourceURL.deletingPathExtension()
        let m4aURL = base.appendingPathExtension("m4a")
        let mp3URL = base.appendingPathExtension("mp3")

        do {
            _ = try await runProcess(
                executable: "/usr/bin/env",
                arguments: Self.m4aArguments(sourceURL: sourceURL, outputURL: m4aURL, reencode: false)
            )
        } catch {
            _ = try await runProcess(
                executable: "/usr/bin/env",
                arguments: Self.m4aArguments(sourceURL: sourceURL, outputURL: m4aURL, reencode: true)
            )
        }

        let mp3 = try? await runProcess(
            executable: "/usr/bin/env",
            arguments: Self.mp3Arguments(sourceURL: sourceURL, outputURL: mp3URL)
        )
        try? fileManager.removeItem(at: sourceURL)
        return (m4aURL, mp3 == nil ? nil : mp3URL)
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
        let extensions = Set(["mp4", "m4v", "mov"])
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

    private func runProcess(executable: String, arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()

            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = DependencyChecker.processEnvironment
            process.standardOutput = stdout
            process.standardError = stderr

            process.terminationHandler = { process in
                let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outputData, encoding: .utf8) ?? ""
                let error = String(data: errorData, encoding: .utf8) ?? ""

                if process.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    continuation.resume(throwing: MediaDownloaderError.processFailed(error))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
