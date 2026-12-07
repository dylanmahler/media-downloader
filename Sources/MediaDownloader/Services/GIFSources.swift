import Foundation

/// X serves GIFs as MP4s. Once one is converted, only the .gif belongs in the downloads folder:
/// the MP4 either moves into the app's own storage (a single GIF keeps it for trimming) or goes.
enum GIFSources {
    static func folder() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let folder = support.appendingPathComponent("MediaDownloader/GIF Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Moves the MP4 a GIF was made from into `folder`, returning its new place, or nil if it couldn't move.
    static func stash(_ video: URL, in folder: URL) -> URL? {
        let destination = folder.appendingPathComponent("\(UUID().uuidString)-\(video.lastPathComponent)")
        do {
            try FileManager.default.moveItem(at: video, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// A post's files with each converted MP4 swapped for its GIF, in order; the converted MP4s are removed.
    static func replacing(_ files: [URL], with gifs: [URL: URL]) -> [URL] {
        files.map { file in
            guard let gif = gifs[file] else { return file }
            try? FileManager.default.removeItem(at: file)
            return gif
        }
    }
}
