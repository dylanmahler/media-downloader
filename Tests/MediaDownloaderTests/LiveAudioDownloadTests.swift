@testable import MediaDownloader
import XCTest

/// Hits the network. Run with `MDL_LIVE_AUDIO_URL=<soundcloud url> swift test --filter LiveAudioDownloadTests`.
final class LiveAudioDownloadTests: XCTestCase {
    func testDownloadsTaggedAudioWithArtwork() async throws {
        let url = try XCTUnwrap(
            ProcessInfo.processInfo.environment["MDL_LIVE_AUDIO_URL"],
            "Set MDL_LIVE_AUDIO_URL to run"
        )
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MDL_LIVE_OUT"]
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path)

        let result = try await MediaDownloaderService().download(sourceURL: url, destinationFolder: folder)
        XCTAssertEqual(result.fileURL.pathExtension, "m4a")
        XCTAssertEqual(result.mp3URL?.pathExtension, "mp3")
        XCTAssertNotNil(result.artworkURL)
        print("MDL-LIVE m4a=\(result.fileURL.path) mp3=\(result.mp3URL?.path ?? "-") art=\(result.artworkURL?.path ?? "-")")
    }

    override func setUp() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MDL_LIVE_AUDIO_URL"] == nil, "Live test; set MDL_LIVE_AUDIO_URL")
    }
}
