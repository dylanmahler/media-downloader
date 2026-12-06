@testable import MediaDownloader
import XCTest

final class YtDlpUpdaterTests: XCTestCase {
    func testChecksAtMostOnceADay() {
        let now = Date()
        XCTAssertTrue(YtDlpUpdater.isDue(lastCheck: nil, now: now))
        XCTAssertFalse(YtDlpUpdater.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(YtDlpUpdater.isDue(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
    }

    func testHomebrewInstallsUpgradeThroughBrew() {
        XCTAssertEqual(
            YtDlpUpdater.updateCommand(forExecutableAt: "/opt/homebrew/Cellar/yt-dlp/2026.11.23/bin/yt-dlp"),
            ["brew", "upgrade", "yt-dlp"]
        )
        XCTAssertEqual(YtDlpUpdater.updateCommand(forExecutableAt: "/nonexistent/bin/yt-dlp"), ["yt-dlp", "-U"])
    }

    func testRecognizesOutdatedExtractorErrors() {
        XCTAssertTrue(YtDlpUpdater.looksLikeOutdatedExtractor("ERROR: [youtube] abc: nsig extraction failed: You may need to update"))
        XCTAssertTrue(YtDlpUpdater.looksLikeOutdatedExtractor("ERROR: [Instagram] x: Unable to extract shared data; please report this issue"))
        XCTAssertFalse(YtDlpUpdater.looksLikeOutdatedExtractor("ERROR: [TikTok] 1: Your IP address is blocked from accessing this post"))
        XCTAssertFalse(YtDlpUpdater.looksLikeOutdatedExtractor("Enter a valid URL."))
    }

    func testSkipsWhenCheckedRecently() async {
        let defaults = UserDefaults(suiteName: "YtDlpUpdaterTests-\(UUID().uuidString)")!
        defaults.set(Date(), forKey: YtDlpUpdater.lastCheckKey)
        let outcome = await YtDlpUpdater(defaults: defaults).update(force: false)
        XCTAssertEqual(outcome, .skipped)
        XCTAssertNil(outcome.message)
    }

    func testOutcomeMessages() {
        XCTAssertEqual(YtDlpUpdater.Outcome.updated(from: "1", to: "2").message, "Updated yt-dlp from 1 to 2.")
        XCTAssertTrue(YtDlpUpdater.Outcome.updated(from: "1", to: "2").didUpdate)
        XCTAssertFalse(YtDlpUpdater.Outcome.upToDate(version: "2").didUpdate)
    }
}
