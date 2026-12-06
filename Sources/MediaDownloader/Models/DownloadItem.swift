import Foundation

struct DownloadItem: Identifiable, Codable, Hashable {
    let id: UUID
    let sourceURL: String
    let title: String
    let filePath: String
    let thumbnailPath: String?
    let createdAt: Date
    /// Converted .gif for X GIF downloads. The MP4 at `filePath` is kept for preview and trimming.
    let gifPath: String?
    /// MP3 for audio-only downloads. The .m4a at `filePath` is kept for preview and trimming.
    let mp3Path: String?

    init(
        id: UUID = UUID(),
        sourceURL: String,
        title: String,
        filePath: String,
        thumbnailPath: String?,
        createdAt: Date,
        gifPath: String? = nil,
        mp3Path: String? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.title = title
        self.filePath = filePath
        self.thumbnailPath = thumbnailPath
        self.createdAt = createdAt
        self.gifPath = gifPath
        self.mp3Path = mp3Path
    }

    var isAudio: Bool {
        mp3Path != nil || URL(fileURLWithPath: filePath).pathExtension.lowercased() == "m4a"
    }

    /// The file to copy or reveal: the GIF or MP3 when there is one, otherwise the download itself.
    var shareFilePath: String {
        if let gifPath, FileManager.default.fileExists(atPath: gifPath) {
            return gifPath
        }

        if let mp3Path, FileManager.default.fileExists(atPath: mp3Path) {
            return mp3Path
        }

        return filePath
    }

    var displayName: String {
        if !title.isEmpty {
            return title
        }

        return fileName
    }

    var fileName: String {
        URL(fileURLWithPath: filePath).lastPathComponent
    }

    var sourceName: String {
        guard let host = URLComponents(string: sourceURL)?.host else {
            return "Web"
        }

        let normalizedHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let source = normalizedHost.split(separator: ".").first.map(String.init) ?? normalizedHost

        switch source.lowercased() {
        case "instagram":
            return "Instagram"
        case "youtube", "youtu":
            return "YouTube"
        case "tiktok":
            return "TikTok"
        case "x", "twitter":
            return "X"
        case "vimeo":
            return "Vimeo"
        default:
            return source.prefix(1).uppercased() + source.dropFirst()
        }
    }
}
