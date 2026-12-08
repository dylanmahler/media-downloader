import XCTest
@testable import MediaDownloader

final class WindowMetricsTests: XCTestCase {
    func testCornersNest() {
        XCTAssertEqual(WindowMetrics.rowRadius, WindowMetrics.panelRadius - WindowMetrics.panelPadding)
        XCTAssertEqual(WindowMetrics.thumbnailRadius, WindowMetrics.rowRadius - WindowMetrics.rowPadding)
        XCTAssertEqual(WindowMetrics.barButtonSize / 2, WindowMetrics.barRadius - WindowMetrics.barInset)
        XCTAssertEqual(WindowMetrics.thumbnailHeight + WindowMetrics.rowPadding * 2, WindowMetrics.rowHeight)
        XCTAssertEqual(WindowMetrics.gap, WindowMetrics.panelPadding)
    }

    func testGlassHeightFitsContent() {
        let glass = WindowChrome.glass
        XCTAssertEqual(glass.contentHeight(historyCount: 0, showsTrim: false), 40 + 64 + 40)
        // Four rows: 4 × 60 + 2 × 8 padding, after an 8pt gap.
        XCTAssertEqual(glass.contentHeight(historyCount: 4, showsTrim: false), 40 + 64 + 8 + 256 + 40)
        // More rows than fit: the panel stays four rows tall, minus the peek.
        XCTAssertEqual(glass.contentHeight(historyCount: 9, showsTrim: false), 40 + 64 + 8 + 252 + 40)
    }

    func testIslandBubbleWrapsTheIsland() {
        let island = WindowChrome.island(CGSize(width: 59, height: 40))
        XCTAssertEqual(island.topInset, 8)
        XCTAssertEqual(island.barHeight, 92)
        XCTAssertEqual(island.islandCutoutWidth, 59 + 24)
        XCTAssertEqual(island.contentWidth, 520)
        XCTAssertEqual(WindowChrome.glass.contentWidth, 680)
        XCTAssertEqual(island.contentHeight(historyCount: 1, showsTrim: true), 8 + 92 + 8 + 520 + 8 + 76 + 40)
    }

    func testCutoutKindComesFromItsWidth() {
        // Dylan's MacBook Pro (Mac17,10) reports a 59 × 40 cutout; notched MacBooks report about 185 × 32.
        XCTAssertEqual(ScreenCutout.classify(CGSize(width: 59, height: 40)), .island(CGSize(width: 59, height: 40)))
        XCTAssertEqual(ScreenCutout.classify(CGSize(width: 185, height: 32)), .notch(CGSize(width: 185, height: 32)))
    }

    func testNotchBubbleStartsAtTheScreenEdge() {
        let notch = WindowChrome.notch(CGSize(width: 185, height: 32))
        XCTAssertEqual(notch.islandSize, CGSize(width: 185, height: 32))
        XCTAssertEqual(notch.topInset, 0)
        XCTAssertEqual(notch.cutoutTop, 0)
        // The same text row below the cutout as the island bar.
        XCTAssertEqual(notch.barHeight, 32 + 60)
        XCTAssertEqual(notch.contentWidth, 520)
        // The island keeps its measured offsets.
        XCTAssertEqual(WindowChrome.island(CGSize(width: 59, height: 40)).cutoutTop, 6)
    }

    func testPillGeometryPerPlacement() {
        let island = PillPlacement.island(CGSize(width: 59, height: 40))
        // Unchanged from the tuned island pill: 7pt down, 34pt tall, 60pt gap for the island.
        XCTAssertEqual(IslandPillView.top(for: island), 7)
        XCTAssertEqual(IslandPillView.capsuleHeight(for: island), 34)
        XCTAssertEqual(IslandPillView.centreWidth(for: island), 60)

        let notch = PillPlacement.notch(CGSize(width: 185, height: 32))
        XCTAssertEqual(IslandPillView.top(for: notch), 0)
        XCTAssertEqual(IslandPillView.capsuleHeight(for: notch), 33)
        XCTAssertEqual(IslandPillView.centreWidth(for: notch), 185)

        XCTAssertEqual(IslandPillView.capsuleHeight(for: .floating), 32)
        XCTAssertEqual(IslandPillView.centreWidth(for: .floating), 0)
    }
}

final class OverallProgressTests: XCTestCase {
    func testVideoThenAudioNeverGoesBackwards() {
        var progress = OverallProgress()
        var seen: [Double] = []
        for f in [0.1, 0.5, 1.0, 0.05, 0.5, 1.0] { seen.append(progress.update(streamFraction: f)) }
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual(seen[2], OverallProgress.firstStreamShare, accuracy: 0.0001)
        XCTAssertEqual(seen.last!, OverallProgress.ceiling, accuracy: 0.0001)
    }

    func testSmallDipIsIgnored() {
        var progress = OverallProgress()
        progress.update(streamFraction: 0.4)
        XCTAssertEqual(progress.update(streamFraction: 0.3), 0.4 * OverallProgress.firstStreamShare, accuracy: 0.0001)
    }
}
