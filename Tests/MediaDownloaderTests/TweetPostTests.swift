@testable import MediaDownloader
import XCTest

final class TweetPostTests: XCTestCase {
    func testFindsTheStatusID() {
        XCTAssertEqual(MediaDownloaderService.tweetID("https://x.com/TheEllenShow/status/440322224407314432"), "440322224407314432")
        XCTAssertEqual(MediaDownloaderService.tweetID("https://mobile.twitter.com/a/status/1?s=20"), "1")
        XCTAssertEqual(MediaDownloaderService.tweetID("https://x.com/a/status/1/photo/1"), "1")
        XCTAssertNil(MediaDownloaderService.tweetID("https://x.com/home"))
        XCTAssertNil(MediaDownloaderService.tweetID("https://www.instagram.com/p/abc/"))
    }

    func testPhotosComeAtFullSizeAndVideosByTheirOrder() throws {
        let json = #"{"__typename": "Tweet", "id_str": "9", "text": "hi", "user": {"screen_name": "someone"}, "mediaDetails": [{"type": "photo", "media_url_https": "https://pbs.twimg.com/media/A.jpg"}, {"type": "video"}, {"type": "photo", "media_url_https": "https://pbs.twimg.com/media/B.png"}, {"type": "animated_gif"}]}"#
        let post = try XCTUnwrap(MediaDownloaderService.tweetPost(json: Data(json.utf8)))
        XCTAssertEqual(post.items, [
            .photo(URL(string: "https://pbs.twimg.com/media/A?format=jpg&name=orig")!),
            .video(index: 1),
            .photo(URL(string: "https://pbs.twimg.com/media/B?format=png&name=orig")!),
            .video(index: 2)
        ])
        XCTAssertEqual(post.baseName, "someone_9")
        XCTAssertTrue(post.hasPhotos)
    }

    func testVideoOnlyAndMissingPostsFallBackToYtDlp() throws {
        let video = #"{"__typename": "Tweet", "id_str": "9", "mediaDetails": [{"type": "video"}]}"#
        XCTAssertFalse(try XCTUnwrap(MediaDownloaderService.tweetPost(json: Data(video.utf8))).hasPhotos)
        XCTAssertNil(MediaDownloaderService.tweetPost(json: Data(#"{"__typename": "TweetTombstone"}"#.utf8)))
        XCTAssertNil(MediaDownloaderService.tweetPost(json: Data("{}".utf8)))
    }

    func testReadsTheCarouselFromXGraphQLAndSkipsTheQuotedPost() throws {
        let json = #"""
        {"data": {"tweetResult": {"result": {"__typename": "TweetWithVisibilityResults", "tweet": {
          "rest_id": "42",
          "core": {"user_results": {"result": {"rest_id": "7", "legacy": {}, "core": {"screen_name": "gnranat"}}}},
          "legacy": {"full_text": "emoticon for you", "extended_entities": {"media": [
            {"type": "photo", "media_url_https": "https://pbs.twimg.com/media/A.jpg"},
            {"type": "photo", "media_url_https": "https://pbs.twimg.com/media/B.png"},
            {"type": "animated_gif", "media_url_https": "https://pbs.twimg.com/tweet_video_thumb/C.jpg"}
          ]}},
          "quoted_status_result": {"result": {"rest_id": "41", "legacy": {"extended_entities": {"media": [
            {"type": "photo", "media_url_https": "https://pbs.twimg.com/media/Q.jpg"}
          ]}}}}
        }}}}}
        """#
        let post = try XCTUnwrap(MediaDownloaderService.tweetPost(graphQL: Data(json.utf8), id: "42"))
        XCTAssertEqual(post.items, [
            .photo(URL(string: "https://pbs.twimg.com/media/A?format=jpg&name=orig")!),
            .photo(URL(string: "https://pbs.twimg.com/media/B?format=png&name=orig")!),
            .video(index: 1)
        ])
        XCTAssertEqual(post.baseName, "gnranat_42")
        XCTAssertEqual(post.title, "emoticon for you")
    }

    func testGraphQLWithoutThePostOrMediaFallsBack() {
        XCTAssertNil(MediaDownloaderService.tweetPost(graphQL: Data(#"{"guest_token": "1"}"#.utf8), id: "42"))
        XCTAssertNil(MediaDownloaderService.tweetPost(graphQL: Data(#"{"rest_id": "42", "legacy": {"full_text": "text only"}}"#.utf8), id: "42"))
        XCTAssertNil(MediaDownloaderService.tweetPost(graphQL: Data("not json".utf8), id: "42"))
    }
}
