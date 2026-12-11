import Foundation

enum AudioFolder {
    /// Moves a finished .m4a into the audio folder, replacing an earlier copy of the same track (its name
    /// carries the source's id). Anything else, and posts with several files, stay where they are.
    static func relocate(_ result: DownloadResult, to folder: URL, fileManager: FileManager = .default) throws -> DownloadResult {
        guard result.files.isEmpty, result.fileURL.pathExtension.lowercased() == "m4a",
              result.fileURL.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL
        else { return result }

        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(result.fileURL.lastPathComponent, isDirectory: false)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: result.fileURL, to: destination)
        var moved = result
        moved.fileURL = destination
        return moved
    }
}
