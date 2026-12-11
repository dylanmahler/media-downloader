@testable import MediaDownloader
import XCTest

final class AutoDownloadPreferenceTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AutoDownloadPreferenceTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testDefaultsToOn() {
        XCTAssertTrue(PreferencesStore(defaults: defaults).autoDownloadCopiedLinks)
    }

    /// Settings and the menu bar item both listen for this to stay in sync.
    func testChangingItPostsOnce() {
        let store = PreferencesStore(defaults: defaults)
        var posts = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .mediaDownloaderAutoDownloadDidChange, object: nil, queue: nil
        ) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        store.autoDownloadCopiedLinks = false
        XCTAssertFalse(PreferencesStore(defaults: defaults).autoDownloadCopiedLinks)
        XCTAssertEqual(posts, 1)

        store.autoDownloadCopiedLinks = false
        XCTAssertEqual(posts, 1, "Setting the same value again shouldn't post")

        store.autoDownloadCopiedLinks = true
        XCTAssertEqual(posts, 2)
    }
}
