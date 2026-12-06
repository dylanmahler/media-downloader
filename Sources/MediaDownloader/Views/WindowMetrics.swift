import AppKit
import SwiftUI

/// One source for the window's geometry. Corners nest: each inner radius is the outer radius minus the inset between them.
enum WindowMetrics {
    static let contentWidth: CGFloat = 680
    /// Room around the surfaces for their shadow, the same on every open side.
    static let shadowInset: CGFloat = 40

    static let barHeight: CGFloat = 64
    static let barRadius: CGFloat = barHeight / 2
    /// The settings button sits this far from the bar's edge, so its circle is concentric with the capsule's end.
    static let barInset: CGFloat = 12
    static let barButtonSize: CGFloat = barHeight - barInset * 2
    static let barTextInset: CGFloat = 24

    static let panelRadius: CGFloat = 24
    static let panelPadding: CGFloat = 8
    /// The gap between bar, trim panel and history matches the panel padding.
    static let gap: CGFloat = panelPadding

    static let rowRadius: CGFloat = panelRadius - panelPadding
    static let rowPadding: CGFloat = 8
    /// Compact rows, so the links still fit in the island's narrower panel.
    static let rowHeight: CGFloat = 60
    static let thumbnailRadius: CGFloat = rowRadius - rowPadding
    static let thumbnailHeight: CGFloat = rowHeight - rowPadding * 2
    static let visibleRowLimit = 4

    static let trimPanelHeight: CGFloat = 520

    static func historyPanelHeight(itemCount: Int) -> CGFloat {
        let visible = min(max(itemCount, 1), visibleRowLimit)
        // With more rows than fit, the last one peeks to show the list scrolls.
        let peek: CGFloat = itemCount > visibleRowLimit ? rowPadding / 2 : 0
        return CGFloat(visible) * rowHeight + panelPadding * 2 - peek
    }
}

/// How the window is drawn on the current screen.
enum WindowChrome: Equatable {
    /// Liquid Glass (frosted material before macOS 26), floating below the menu bar.
    case glass
    /// A dark bubble that wraps around the screen's island, like Siri: the island stretches out into it.
    case island(CGSize)

    var islandSize: CGSize? {
        if case .island(let size) = self { return size }
        return nil
    }

    /// The cut-out at the top of the screen, if it has one.
    static func forScreen(_ screen: NSScreen?) -> WindowChrome {
        guard let screen, let size = islandSize(of: screen) else { return .glass }
        return .island(size)
    }

    static func islandSize(of screen: NSScreen) -> CGSize? {
        let height = screen.safeAreaInsets.top
        let left = screen.auxiliaryTopLeftArea
        let right = screen.auxiliaryTopRightArea
        guard height > 0, let left, let right, !left.isEmpty, !right.isEmpty else { return nil }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// Measured from Siri's reference frames: the bar starts a little below the screen's top edge, so the
    /// island's top merges into it from above, and ends a text row below the island.
    static let islandBarTop: CGFloat = 8
    /// The system's island pill starts this far below the screen's top edge (measured from its frames).
    static let islandPillTop: CGFloat = 6
    static let islandTextRow: CGFloat = 60
    static func wrappedHeight(island: CGSize) -> CGFloat {
        island.height + islandTextRow - islandBarTop
    }
    /// Clear space on each side of the island's cut-out, where nothing is drawn.
    static let islandClearance: CGFloat = 12

    /// Island chrome matches Siri's bar width (measured from its frames); glass keeps the wider panels.
    static let islandContentWidth: CGFloat = 520
    var contentWidth: CGFloat {
        islandSize == nil ? WindowMetrics.contentWidth : Self.islandContentWidth
    }

    var barHeight: CGFloat {
        guard let islandSize else { return WindowMetrics.barHeight }
        return Self.wrappedHeight(island: islandSize)
    }

    /// Glass floats with shadow room above it; the island bubble starts just below the screen's top edge.
    var topInset: CGFloat {
        islandSize == nil ? WindowMetrics.shadowInset : Self.islandBarTop
    }

    /// The part of the bar the island covers, plus clearance either side.
    var islandCutoutWidth: CGFloat {
        guard let islandSize else { return 0 }
        return islandSize.width + Self.islandClearance * 2
    }

    func contentHeight(historyCount: Int, showsTrim: Bool) -> CGFloat {
        var height = topInset + barHeight + WindowMetrics.shadowInset
        if showsTrim { height += WindowMetrics.gap + WindowMetrics.trimPanelHeight }
        if historyCount > 0 { height += WindowMetrics.gap + WindowMetrics.historyPanelHeight(itemCount: historyCount) }
        return height
    }
}

/// What the app delegate tells the content: which chrome to draw and whether it is opening or closing.
final class WindowPresentation: ObservableObject {
    @Published var chrome: WindowChrome = .glass
    @Published private(set) var isOpen = false
    /// Bumps on every open so the content replays its entrance.
    @Published private(set) var openCount = 0

    /// How long the close takes before the window is ordered out. The island close runs in two beats
    /// (the panel dissolves, then the bar retracts into the island), so it needs longer.
    var closeDuration: TimeInterval {
        chrome.islandSize == nil ? 0.16 : 0.36
    }

    var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func open() {
        isOpen = true
        openCount += 1
    }

    func close() {
        isOpen = false
    }
}
