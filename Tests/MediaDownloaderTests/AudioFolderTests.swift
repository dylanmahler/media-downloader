@testable import MediaDownloader
import XCTest

final class AudioFolderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testMovesAudioIntoTheAudioFolder() throws {
        let file = root.appendingPathComponent("Track [123].m4a")
        try Data("a".utf8).write(to: file)
        let audio = root.appendingPathComponent("Music/Media Downloader", isDirectory: true)

        let moved = try AudioFolder.relocate(DownloadResult(fileURL: file, title: "Track"), to: audio)

        XCTAssertEqual(moved.fileURL.deletingLastPathComponent().standardizedFileURL, audio.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testReplacesAnEarlierCopyOfTheSameTrack() throws {
        let audio = root.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: audio.appendingPathComponent("Track [123].m4a"))
        let file = root.appendingPathComponent("Track [123].m4a")
        try Data("new".utf8).write(to: file)

        let moved = try AudioFolder.relocate(DownloadResult(fileURL: file, title: "Track"), to: audio)
        XCTAssertEqual(try String(contentsOf: moved.fileURL, encoding: .utf8), "new")
    }

    func testLeavesVideoAndPostsAlone() throws {
        let video = root.appendingPathComponent("Clip.mp4")
        try Data().write(to: video)
        let audio = root.appendingPathComponent("Audio", isDirectory: true)
        XCTAssertEqual(try AudioFolder.relocate(DownloadResult(fileURL: video, title: "Clip"), to: audio).fileURL, video)

        let m4a = root.appendingPathComponent("Song.m4a")
        try Data().write(to: m4a)
        let post = DownloadResult(fileURL: m4a, title: "Post", files: [m4a])
        XCTAssertEqual(try AudioFolder.relocate(post, to: audio).fileURL, m4a)
    }

    func testDefaultsToMusicSubfolder() {
        let defaults = UserDefaults(suiteName: "AudioFolderTests")!
        defaults.removePersistentDomain(forName: "AudioFolderTests")
        XCTAssertEqual(PreferencesStore(defaults: defaults).audioFolder.lastPathComponent, "Media Downloader")
        XCTAssertEqual(PreferencesStore(defaults: defaults).audioFolder.deletingLastPathComponent().lastPathComponent, "Music")
    }
}
