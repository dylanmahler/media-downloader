import XCTest
@testable import MediaDownloader

final class GIFSourcesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func touch(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    /// A GIF from X leaves only the .gif in the downloads folder, and the row shares only the .gif.
    func testSingleGIFLeavesOnlyTheGIF() throws {
        let video = try touch("clip.mp4")
        let gif = try touch("clip.gif")
        let store = root.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)

        let stashed = try XCTUnwrap(GIFSources.stash(video, in: store))

        XCTAssertFalse(FileManager.default.fileExists(atPath: video.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stashed.path))
        let downloads = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0 != "store" }
        XCTAssertEqual(downloads, ["clip.gif"])

        let item = DownloadItem(
            sourceURL: "https://x.com/someone/status/1", title: "", filePath: stashed.path,
            thumbnailPath: nil, createdAt: Date(), gifPath: gif.path
        )
        XCTAssertEqual(item.shareFileURLs.map(\.lastPathComponent), ["clip.gif"])
        XCTAssertTrue(item.isTrimmable)
    }

    /// In a mixed post each GIF takes its MP4's place, in order, and the MP4 goes.
    func testMixedPostSwapsGIFsInPlace() throws {
        let photo = try touch("p_1.jpg")
        let video = try touch("p_2.mp4")
        let gif = try touch("p_2.gif")
        let other = try touch("p_3.mp4")

        let files = GIFSources.replacing([photo, video, other], with: [video: gif])

        XCTAssertEqual(files, [photo, gif, other])
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }
}
