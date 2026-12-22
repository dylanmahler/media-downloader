@testable import MediaDownloader
import AppKit
import XCTest

final class CopiedLinkTests: XCTestCase {
    func testDetectsMediaLinks() {
        for link in [
            "https://x.com/shinypotato____/status/2128919370856624501",
            "https://twitter.com/a/status/1?s=20",
            "https://mobile.twitter.com/a/status/1",
            "https://www.tiktok.com/@patroxofficial/video/6742501081818877190",
            "https://vm.tiktok.com/ZMabc123/",
            "https://www.instagram.com/reel/Cabc123/",
            "https://www.youtube.com/watch?v=aqz-KE-bpKQ",
            "https://youtu.be/aqz-KE-bpKQ",
            "https://www.youtube.com/shorts/abc123",
            "https://soundcloud.com/forss/flickermood",
            "https://www.cosmos.so/e/2107587668",
            "https://cosmos.so/e/2107587668?utm_source=share",
            "  https://x.com/a/status/1\n"
        ] {
            XCTAssertNotNil(CopiedLinkDetector.mediaURL(from: link), link)
        }
    }

    func testIgnoresEverythingElse() {
        for text in [
            "https://x.com/shinypotato____",
            "https://x.com/home",
            "https://www.youtube.com/",
            "https://www.youtube.com/@channel",
            "https://soundcloud.com/forss",
            "https://soundcloud.com/discover/sets",
            "https://www.instagram.com/someone/",
            "https://www.cosmos.so/audreyelli",
            "https://www.cosmos.so/audreyelli/posters",
            "https://www.cosmos.so/e/",
            "https://example.com/a/status/1",
            "x.com/a/status/1",
            "look at https://x.com/a/status/1",
            "/Users/someone/Downloads/clip.gif",
            "hello"
        ] {
            XCTAssertNil(CopiedLinkDetector.mediaURL(from: text), text)
        }
    }

    @MainActor
    func testWatcherReportsNewLinksOnlyAndSkipsFiles() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("CopiedLinkTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("https://x.com/old/status/1", forType: .string)

        var seen: [String] = []
        let watcher = ClipboardLinkWatcher(pasteboard: pasteboard) { seen.append($0) }
        watcher.poll()
        XCTAssertEqual(seen, [], "what was already copied is ignored")

        pasteboard.clearContents()
        pasteboard.setString("https://x.com/new/status/2", forType: .string)
        watcher.poll()
        watcher.poll()
        XCTAssertEqual(seen, ["https://x.com/new/status/2"], "each copy is reported once")

        // The app's own copy of a finished download: a file URL plus its path as text.
        let file = URL(fileURLWithPath: "/tmp/x.com/status/3")
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
        pasteboard.setString("https://x.com/a/status/3", forType: .string)
        watcher.poll()
        XCTAssertEqual(seen.count, 1)
    }

    func testAutoDownloadIsOnByDefault() {
        let defaults = UserDefaults(suiteName: "CopiedLinkTests-\(UUID().uuidString)")!
        let preferences = PreferencesStore(defaults: defaults)
        XCTAssertTrue(preferences.autoDownloadCopiedLinks)
        preferences.autoDownloadCopiedLinks = false
        XCTAssertFalse(PreferencesStore(defaults: defaults).autoDownloadCopiedLinks)
    }
}
