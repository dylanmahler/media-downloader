@testable import MediaDownloader
import XCTest

final class CosmosElementTests: XCTestCase {
    func testOnlyElementLinksHaveAnID() {
        XCTAssertEqual(MediaDownloaderService.cosmosElementID("https://www.cosmos.so/e/2107587668"), "2107587668")
        XCTAssertEqual(MediaDownloaderService.cosmosElementID(" https://cosmos.so/e/1/?a=b\n"), "1")
        XCTAssertNil(MediaDownloaderService.cosmosElementID("https://www.cosmos.so/audreyelli/posters"))
        XCTAssertNil(MediaDownloaderService.cosmosElementID("https://www.cosmos.so/e/abc"))
        XCTAssertNil(MediaDownloaderService.cosmosElementID("https://notcosmos.so/e/1"))
    }

    /// Trimmed from a real page: the site-wide block has a logo ImageObject that must not be picked.
    func testReadsTheOriginalImageFromThePage() throws {
        let html = #"""
        <script type="application/ld+json">{"@type":"Organization","logo":{"@type":"ImageObject","contentUrl":"https://www.cosmos.so/logo.png"}}</script>
        <script type="application/ld+json">{"@context":"https://schema.org","@type":"ImageObject","name":"Element #2107587668","description":"Japanese movie poster for \u003cn\u003eA Hard Day's Night\u003c/n\u003e (1964).","contentUrl":"https://cdn.cosmos.so/8d612bfd-2b7b-458c-ac99-af7c406eef97","author":{"@type":"Person","name":"audreyelli"}}</script>
        """#
        let element = try XCTUnwrap(MediaDownloaderService.cosmosElement(html: html))
        XCTAssertEqual(element.mediaURL.absoluteString, "https://cdn.cosmos.so/8d612bfd-2b7b-458c-ac99-af7c406eef97")
        XCTAssertFalse(element.isVideo)
        XCTAssertEqual(element.title, "Japanese movie poster for A Hard Day's Night (1964).")
        XCTAssertEqual(element.uploader, "audreyelli")
    }

    func testUncaptionedImagesVideosAndEmptyPages() throws {
        let image = #"<script type="application/ld+json">{"@type":"ImageObject","description":"","contentUrl":"https://cdn.cosmos.so/a"}</script>"#
        XCTAssertEqual(MediaDownloaderService.cosmosElement(html: image)?.title, "Cosmos image")
        let video = #"<script type="application/ld+json">{"@type":"VideoObject","contentUrl":"https://cdn.cosmos.so/a.mp4"}</script>"#
        XCTAssertEqual(MediaDownloaderService.cosmosElement(html: video)?.isVideo, true)
        XCTAssertNil(MediaDownloaderService.cosmosElement(html: "<html></html>"))
    }

    /// Hits the network. Run with `MDL_LIVE_COSMOS_URL=<cosmos.so/e/ link> swift test --filter CosmosElementTests`.
    func testLiveDownload() async throws {
        let url = ProcessInfo.processInfo.environment["MDL_LIVE_COSMOS_URL"]
        try XCTSkipIf(url == nil, "Live test; set MDL_LIVE_COSMOS_URL")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let result = try await MediaDownloaderService().download(sourceURL: try XCTUnwrap(url), destinationFolder: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.fileURL.path))
        print("MDL-LIVE cosmos=\(result.fileURL.path) title=\(result.title)")
    }
}
