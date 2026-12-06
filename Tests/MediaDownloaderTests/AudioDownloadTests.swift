@testable import MediaDownloader
import XCTest

final class AudioDownloadTests: XCTestCase {
    func testDetectsAudioOnlyFromVideoCodec() {
        XCTAssertTrue(MediaDownloaderService.isAudioOnly(videoCodecLine: MediaDownloaderService.videoCodecPrefix + "none"))
        XCTAssertFalse(MediaDownloaderService.isAudioOnly(videoCodecLine: MediaDownloaderService.videoCodecPrefix + "avc1.64001F"))
        XCTAssertFalse(MediaDownloaderService.isAudioOnly(videoCodecLine: MediaDownloaderService.videoCodecPrefix + "NA"))
    }

    func testM4AArgumentsRemuxWithoutVideo() {
        let arguments = MediaDownloaderService.audioArguments(
            sourceURL: URL(fileURLWithPath: "/tmp/track.mp4"),
            format: .m4a,
            outputURL: URL(fileURLWithPath: "/tmp/track.m4a"),
            copyStream: true
        )
        XCTAssertTrue(arguments.contains("-vn"))
        XCTAssertEqual(arguments.firstIndex(of: "-c:a").map { arguments[$0 + 1] }, "copy")
        XCTAssertEqual(arguments.last, "/tmp/track.m4a")
    }

    func testMP3ArgumentsUseLame() {
        let arguments = MediaDownloaderService.audioArguments(
            sourceURL: URL(fileURLWithPath: "/tmp/track.mp4"),
            format: .mp3,
            outputURL: URL(fileURLWithPath: "/tmp/track.mp3"),
            copyStream: false
        )
        XCTAssertEqual(arguments.firstIndex(of: "-c:a").map { arguments[$0 + 1] }, "libmp3lame")
        XCTAssertEqual(arguments.last, "/tmp/track.mp3")
    }

    func testAudioFormatPreferenceDefaultsToM4AAndPersists() {
        let defaults = UserDefaults(suiteName: "AudioDownloadTests-\(UUID().uuidString)")!
        let store = PreferencesStore(defaults: defaults)
        XCTAssertEqual(store.audioFormat, .m4a)
        store.audioFormat = .mp3
        XCTAssertEqual(PreferencesStore(defaults: defaults).audioFormat, .mp3)
    }

    func testDownloadItemRecognizesAudioFiles() {
        let audio = DownloadItem(sourceURL: "https://soundcloud.com/a/b", title: "t", filePath: "/tmp/a.mp3", thumbnailPath: nil, createdAt: Date())
        let video = DownloadItem(sourceURL: "https://x.com/a", title: "t", filePath: "/tmp/a.mp4", thumbnailPath: nil, createdAt: Date())
        XCTAssertTrue(audio.isAudio)
        XCTAssertFalse(video.isAudio)
        XCTAssertEqual(audio.sourceName, "SoundCloud")
    }
}
