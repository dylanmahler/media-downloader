@testable import MediaDownloader
import XCTest

final class InstagramPostTests: XCTestCase {
    func testCopiedLinksIncludeTheNewUsernameForm() {
        for link in [
            "https://www.instagram.com/maohiregion/p/DU7OUGyiNxu/",
            "https://www.instagram.com/p/DU7OUGyiNxu/?img_index=1",
            "https://www.instagram.com/someone/reel/Cabc123/"
        ] {
            XCTAssertNotNil(CopiedLinkDetector.mediaURL(from: link), link)
        }
        for text in ["https://www.instagram.com/maohiregion/", "https://www.instagram.com/maohiregion/tagged/"] {
            XCTAssertNil(CopiedLinkDetector.mediaURL(from: text), text)
        }
    }

    func testOnlyPostsTakeThePhotoPath() {
        XCTAssertTrue(MediaDownloaderService.isInstagramPost("https://www.instagram.com/p/DU7OUGyiNxu/"))
        XCTAssertTrue(MediaDownloaderService.isInstagramPost("https://www.instagram.com/maohiregion/p/DU7OUGyiNxu/"))
        XCTAssertFalse(MediaDownloaderService.isInstagramPost("https://www.instagram.com/reel/Cabc123/"))
        XCTAssertFalse(MediaDownloaderService.isInstagramPost("https://x.com/a/p/1"))
    }

    private func entry(_ id: String, video: Bool) -> String {
        let formats = video ? #"[{"url": "https://cdn/v.mp4"}]"# : "[]"
        return #"{"id": "\#(id)", "formats": \#(formats), "thumbnail": "https://cdn/\#(id).jpg?stp=dst-jpg_e35_tt6", "thumbnails": [{"url": "https://cdn/\#(id)-small.jpg"}]}"#
    }

    func testACarouselOfPhotosIsEveryOriginalImage() throws {
        let json = #"{"_type": "playlist", "id": "DU7OUGyiNxu", "title": "Post by maohiregion", "channel": "maohiregion", "entries": [\#(entry("a", video: false)), \#(entry("b", video: false))]}"#
        let post = try XCTUnwrap(MediaDownloaderService.instagramPost(json: Data(json.utf8)))
        XCTAssertEqual(post.items, [.photo(URL(string: "https://cdn/a.jpg?stp=dst-jpg_e35_tt6")!), .photo(URL(string: "https://cdn/b.jpg?stp=dst-jpg_e35_tt6")!)])
        XCTAssertEqual(post.baseName, "maohiregion_DU7OUGyiNxu")
    }

    func testAMixedCarouselKeepsTheVideosInPlace() throws {
        let json = #"{"_type": "playlist", "id": "X", "entries": [\#(entry("a", video: false)), \#(entry("b", video: true)), null]}"#
        let post = try XCTUnwrap(MediaDownloaderService.instagramPost(json: Data(json.utf8)))
        XCTAssertEqual(post.items, [.photo(URL(string: "https://cdn/a.jpg?stp=dst-jpg_e35_tt6")!), .video(index: 2)])
    }

    func testASingleVideoPostIsJustAVideo() throws {
        let post = try XCTUnwrap(MediaDownloaderService.instagramPost(json: Data(entry("v", video: true).utf8)))
        XCTAssertEqual(post.items, [.video(index: 1)])
    }

    func testLoginWallsAreRecognised() {
        XCTAssertTrue(MediaDownloaderService.looksLikeInstagramLogin("ERROR: [Instagram] X: Requested content is not available, rate-limit reached or login required. Use --cookies"))
        XCTAssertFalse(MediaDownloaderService.looksLikeInstagramLogin("ERROR: Unable to download webpage: timed out"))
    }

    @MainActor
    func testIslandLabels() {
        XCTAssertEqual(IslandPillController.label(forStatus: "Downloaded photo and copied."), "Photo copied")
        XCTAssertEqual(IslandPillController.label(forStatus: "Downloaded 4 photos and copied."), "4 photos copied")
        XCTAssertEqual(IslandPillController.label(forStatus: "Downloaded 3 files and copied."), "3 files copied")
        XCTAssertEqual(IslandPillController.label(forStatus: "Downloaded and copied."), "Copied")
        XCTAssertEqual(IslandPillController.label(forStatus: "Instagram needs a login for this post."), "Couldn't download")
    }

    func testPostRowsSummariseAndSkipTrim() throws {
        let post = DownloadItem(sourceURL: "u", title: "t", filePath: "/a_1.jpg", thumbnailPath: nil, createdAt: .now,
                                filePaths: ["/a_1.jpg", "/a_2.jpg"])
        XCTAssertEqual(post.contentSummary, "2 photos")
        XCTAssertFalse(post.isTrimmable)
        let mixed = DownloadItem(sourceURL: "u", title: "t", filePath: "/a_1.jpg", thumbnailPath: nil, createdAt: .now,
                                 filePaths: ["/a_1.jpg", "/a_2.mp4"])
        XCTAssertEqual(mixed.contentSummary, "2 files")
        let photo = DownloadItem(sourceURL: "u", title: "t", filePath: "/a.jpg", thumbnailPath: nil, createdAt: .now, filePaths: ["/a.jpg"])
        XCTAssertEqual(photo.contentSummary, "Photo")
        let video = DownloadItem(sourceURL: "u", title: "t", filePath: "/a.mp4", thumbnailPath: nil, createdAt: .now)
        XCTAssertNil(video.contentSummary)
        XCTAssertTrue(video.isTrimmable)
    }

    func testOldHistoryStillLoads() throws {
        let json = #"{"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "sourceURL": "u", "title": "t", "filePath": "/a.mp4", "createdAt": 0}"#
        let item = try JSONDecoder().decode(DownloadItem.self, from: Data(json.utf8))
        XCTAssertNil(item.filePaths)
    }
}
