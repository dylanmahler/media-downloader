@testable import MediaDownloader
import XCTest

final class AudioExportTests: XCTestCase {
    func testDetectsAudioOnlySource() {
        XCTAssertTrue(MediaDownloaderService.isAudioOnly(videoCodecLine: MediaDownloaderService.videoCodecPrefix + "none"))
    }

    func testIgnoresVideoSource() {
        XCTAssertFalse(MediaDownloaderService.isAudioOnly(videoCodecLine: MediaDownloaderService.videoCodecPrefix + "avc1.64001F"))
        XCTAssertFalse(MediaDownloaderService.isAudioOnly(videoCodecLine: MediaDownloaderService.videoCodecPrefix + "NA"))
    }

    func testM4AArgumentsCopyAudioWithoutVideo() {
        let arguments = MediaDownloaderService.m4aArguments(
            sourceURL: URL(fileURLWithPath: "/tmp/song.mp4"),
            outputURL: URL(fileURLWithPath: "/tmp/song.m4a"),
            reencode: false
        )
        XCTAssertEqual(arguments.firstIndex(of: "-map").map { arguments[$0 + 1] }, "0:a:0")
        XCTAssertFalse(arguments.contains("1:v:0"))
        XCTAssertEqual(arguments.firstIndex(of: "-c:a").map { arguments[$0 + 1] }, "copy")
        XCTAssertEqual(arguments.last, "/tmp/song.m4a")
    }

    func testMP3ArgumentsUseLame() {
        let arguments = MediaDownloaderService.mp3Arguments(
            sourceURL: URL(fileURLWithPath: "/tmp/song.mp4"),
            outputURL: URL(fileURLWithPath: "/tmp/song.mp3")
        )
        XCTAssertEqual(arguments.firstIndex(of: "-c:a").map { arguments[$0 + 1] }, "libmp3lame")
        XCTAssertEqual(arguments.last, "/tmp/song.mp3")
    }

    func testAudioItemSharesMP3AndTrimsToM4A() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let m4a = folder.appendingPathComponent("song.m4a")
        let mp3 = folder.appendingPathComponent("song.mp3")
        FileManager.default.createFile(atPath: m4a.path, contents: Data())
        FileManager.default.createFile(atPath: mp3.path, contents: Data())

        let item = DownloadItem(
            sourceURL: "https://soundcloud.com/a/b",
            title: "song",
            filePath: m4a.path,
            thumbnailPath: nil,
            createdAt: Date(),
            mp3Path: mp3.path
        )
        XCTAssertTrue(item.isAudio)
        XCTAssertEqual(item.shareFilePath, mp3.path)
        XCTAssertEqual(TrimExportService.trimExtension(for: m4a), "m4a")
        XCTAssertEqual(TrimExportService.trimExtension(for: folder.appendingPathComponent("clip.mp4")), "mp4")
    }

    func testOldHistoryWithoutMP3PathStillDecodes() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","sourceURL":"https://x.com/a","title":"t","filePath":"/tmp/a.mp4","createdAt":0}"#
        let item = try JSONDecoder().decode(DownloadItem.self, from: Data(json.utf8))
        XCTAssertNil(item.mp3Path)
        XCTAssertFalse(item.isAudio)
    }

    func testParsesAudioTagsFromYtDlpJSON() throws {
        let line = MediaDownloaderService.audioTagsPrefix
            + #"{"title": "Flickermood", "artist": null, "uploader": "Forss", "genre": "Electronic", "upload_date": "20070922", "thumbnail": "https://i1.sndcdn.com/artworks-1-original.jpg"}"#
        let tags = try XCTUnwrap(MediaDownloaderService.audioTags(line: line))
        XCTAssertEqual(tags.title, "Flickermood")
        XCTAssertEqual(tags.artistName, "Forss")
        XCTAssertEqual(tags.year, "2007")
        XCTAssertEqual(tags.artworkURL?.host, "i1.sndcdn.com")
    }

    func testRejectsNonWebArtworkAndMalformedJSON() {
        XCTAssertNil(MediaDownloaderService.AudioTags(thumbnail: "file:///etc/hosts").artworkURL)
        XCTAssertNil(MediaDownloaderService.audioTags(line: MediaDownloaderService.audioTagsPrefix + "NA"))
    }

    func testMetadataArgumentsSkipEmptyValues() {
        let tags = MediaDownloaderService.AudioTags(title: "Song", artist: "", uploader: "Uploader", upload_date: "20240101")
        XCTAssertEqual(
            MediaDownloaderService.metadataArguments(tags),
            ["-metadata", "title=Song", "-metadata", "artist=Uploader", "-metadata", "date=2024"]
        )
    }

    func testCoverArtIsEmbeddedAsAttachedPicture() {
        let cover = URL(fileURLWithPath: "/tmp/cover.jpg")
        let tags = MediaDownloaderService.AudioTags(title: "Song", artist: "Artist")
        let m4a = MediaDownloaderService.m4aArguments(
            sourceURL: URL(fileURLWithPath: "/tmp/song.mp4"), coverURL: cover, tags: tags,
            outputURL: URL(fileURLWithPath: "/tmp/song.m4a"), reencode: false
        )
        let mp3 = MediaDownloaderService.mp3Arguments(
            sourceURL: URL(fileURLWithPath: "/tmp/song.mp4"), coverURL: cover, tags: tags,
            outputURL: URL(fileURLWithPath: "/tmp/song.mp3")
        )

        for arguments in [m4a, mp3] {
            XCTAssertTrue(arguments.contains(cover.path))
            XCTAssertTrue(arguments.contains("1:v:0"))
            XCTAssertEqual(arguments.firstIndex(of: "-c:v").map { arguments[$0 + 1] }, "mjpeg")
            XCTAssertEqual(arguments.firstIndex(of: "-disposition:v:0").map { arguments[$0 + 1] }, "attached_pic")
            XCTAssertTrue(arguments.contains("title=Song"))
            XCTAssertTrue(arguments.contains("artist=Artist"))
        }
        XCTAssertEqual(mp3.firstIndex(of: "-id3v2_version").map { mp3[$0 + 1] }, "3")
    }
}
