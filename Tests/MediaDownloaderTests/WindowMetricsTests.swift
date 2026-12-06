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
        XCTAssertEqual(island.topInset, 0)
        XCTAssertEqual(island.barHeight, 100)
        XCTAssertEqual(island.islandCutoutWidth, 59 + 24)
        XCTAssertEqual(island.contentWidth, 520)
        XCTAssertEqual(WindowChrome.glass.contentWidth, 680)
        XCTAssertEqual(island.contentHeight(historyCount: 1, showsTrim: true), 0 + 100 + 8 + 520 + 8 + 76 + 40)
    }
}
