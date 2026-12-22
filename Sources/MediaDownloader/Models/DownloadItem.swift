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
    /// Every file of an Instagram post (photos and any videos), in order; nil for single-file downloads.
    /// `filePath` is the first of them.
    let filePaths: [String]?

    init(
        id: UUID = UUID(),
        sourceURL: String,
        title: String,
        filePath: String,
        thumbnailPath: String?,
        createdAt: Date,
        gifPath: String? = nil,
        filePaths: [String]? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.title = title
        self.filePath = filePath
        self.thumbnailPath = thumbnailPath
        self.createdAt = createdAt
        self.gifPath = gifPath
        self.filePaths = filePaths
    }

    static let photoExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "avif"]

    /// A photo, or a post of several files: there's nothing to trim.
    var isTrimmable: Bool {
        filePaths == nil && !Self.photoExtensions.contains(URL(fileURLWithPath: filePath).pathExtension.lowercased())
    }

    /// What a post holds, for the row and the island: "Photo", "4 photos", "3 files"; nil for a single video.
    var contentSummary: String? {
        let paths = filePaths ?? [filePath]
        let photos = paths.filter { Self.photoExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }.count
        if paths.count == 1 { return photos == 1 ? "Photo" : nil }
        return photos == paths.count ? "\(paths.count) photos" : "\(paths.count) files"
    }

    /// The files to copy, drag or reveal: all of a post's files, otherwise the one share file. Missing files are left out.
    var shareFileURLs: [URL] {
        (filePaths ?? [shareFilePath])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map(URL.init(fileURLWithPath:))
    }

    var isAudio: Bool {
        URL(fileURLWithPath: filePath).pathExtension.lowercased() == "m4a"
    }

    /// The file to copy or reveal: the GIF when there is one, otherwise the download itself.
    var shareFilePath: String {
        if let gifPath, FileManager.default.fileExists(atPath: gifPath) {
            return gifPath
        }

        return filePath
    }

    /// The file a history row drags out as, or nil if it has been moved or deleted.
    var dragFileURL: URL? {
        FileManager.default.fileExists(atPath: shareFilePath) ? URL(fileURLWithPath: shareFilePath) : nil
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
