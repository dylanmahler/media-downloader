@testable import MediaDownloader
import AppKit
import XCTest

final class HistoryDragTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func item(file: String, gif: String? = nil) -> DownloadItem {
        DownloadItem(
            sourceURL: "https://x.com/a/status/1",
            title: "t",
            filePath: folder.appendingPathComponent(file).path,
            thumbnailPath: nil,
            createdAt: Date(),
            gifPath: gif.map { folder.appendingPathComponent($0).path }
        )
    }

    private func touch(_ name: String) {
        FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data())
    }

    func testDragsTheGIFWhenThereIsOne() {
        touch("clip.mp4")
        touch("clip.gif")
        XCTAssertEqual(item(file: "clip.mp4", gif: "clip.gif").dragFileURL?.lastPathComponent, "clip.gif")
    }

    func testDragsTheDownloadOtherwise() {
        touch("song.m4a")
        XCTAssertEqual(item(file: "song.m4a").dragFileURL?.lastPathComponent, "song.m4a")
    }

    func testNothingToDragWhenTheFileIsGone() {
        XCTAssertNil(item(file: "missing.mp4").dragFileURL)
    }

    func testDragPutsAPlainFileURLOnThePasteboard() throws {
        // What the AppKit drag writes; Electron/Chromium apps read public.file-url from here.
        touch("clip.gif")
        let url = try XCTUnwrap(item(file: "clip.gif").dragFileURL)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("HistoryDragTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([url as NSURL]))
        XCTAssertTrue(pasteboard.types?.contains(.fileURL) == true)
        XCTAssertEqual(pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL, url)
    }
}
