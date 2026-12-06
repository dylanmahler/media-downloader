@testable import MediaDownloader
import XCTest

final class DownloadProgressTests: XCTestCase {
    func testParsesPercentString() {
        let prefix = MediaDownloaderService.progressPrefix
        XCTAssertEqual(MediaDownloaderService.progressFraction(line: prefix + " 42.3%")!, 0.423, accuracy: 0.0001)
        XCTAssertEqual(MediaDownloaderService.progressFraction(line: prefix + "100.0%"), 1)
        XCTAssertEqual(MediaDownloaderService.progressFraction(line: "  " + prefix + "  0.0%"), 0)
    }

    func testIgnoresOtherLinesAndUnknownPercent() {
        XCTAssertNil(MediaDownloaderService.progressFraction(line: "/tmp/file.mp4"))
        XCTAssertNil(MediaDownloaderService.progressFraction(line: MediaDownloaderService.progressPrefix + "Unknown"))
    }

    func testCollectorReportsCompleteLinesAcrossChunks() {
        let lines = LockedLines()
        let collector = ProcessOutputCollector { lines.add($0) }
        collector.append(Data("MDL-PROGRESS: 1".utf8))
        collector.append(Data("0.0%\nMDL-PROGRESS: 20.0%\r\n/tmp/out".utf8))
        collector.append(Data(".mp4\n".utf8))

        XCTAssertEqual(lines.all, ["MDL-PROGRESS: 10.0%", "MDL-PROGRESS: 20.0%", "/tmp/out.mp4"])
        XCTAssertEqual(collector.finish(), "MDL-PROGRESS: 10.0%\nMDL-PROGRESS: 20.0%\r\n/tmp/out.mp4\n")
    }
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
