import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

actor ThumbnailGenerator {
    private let fileManager = FileManager.default

    func thumbnailPath(for videoURL: URL) async throws -> URL {
        let directory = try thumbnailDirectory()
        let outputURL = directory.appendingPathComponent(videoURL.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("jpg")

        if fileManager.fileExists(atPath: outputURL.path) {
            return outputURL
        }

        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 160)

        let cgImage = try generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil)
        let data = NSMutableData()

        guard
            let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            return outputURL
        }

        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: 0.78
        ] as CFDictionary)
        CGImageDestinationFinalize(destination)
        try data.write(to: outputURL, options: .atomic)
        return outputURL
    }

    /// Stores cover art (for audio downloads) as the history thumbnail.
    func thumbnailPath(forArtwork imageURL: URL, named mediaURL: URL) throws -> URL {
        let outputURL = try thumbnailDirectory()
            .appendingPathComponent(mediaURL.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("jpg")

        guard
            let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
            let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480
            ] as CFDictionary)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: 0.85
        ] as CFDictionary)
        CGImageDestinationFinalize(destination)
        try data.write(to: outputURL, options: .atomic)
        return outputURL
    }

    private func thumbnailDirectory() throws -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = support.appendingPathComponent("MediaDownloader/Thumbnails", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
