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

        let updates = ProgressRecorder()
        let result = try await MediaDownloaderService().download(sourceURL: url, destinationFolder: folder) {
            updates.add($0)
        }
        XCTAssertFalse(updates.all.isEmpty, "expected progress updates")
        XCTAssertEqual(updates.all.last ?? 0, 1, accuracy: 0.001)
        print("MDL-LIVE progress updates=\(updates.all.count) first=\(updates.all.first ?? -1)")
        XCTAssertEqual(result.fileURL.pathExtension, "m4a")
        XCTAssertNotNil(result.artworkURL)
        print("MDL-LIVE m4a=\(result.fileURL.path) art=\(result.artworkURL?.path ?? "-")")
    }

    override func setUp() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MDL_LIVE_AUDIO_URL"] == nil, "Live test; set MDL_LIVE_AUDIO_URL")
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func add(_ value: Double) { lock.lock(); values.append(value); lock.unlock() }
    var all: [Double] { lock.lock(); defer { lock.unlock() }; return values }
}
