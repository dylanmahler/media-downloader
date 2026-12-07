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

/// The camera cutout at the top of a screen. macOS only reports its geometry (the gap between the two
/// auxiliary top areas, as tall as the top safe-area inset), not what kind it is, so the kind is read
/// from its width: a Dynamic Island is about 59pt wide, a notch about 180–200pt.
enum ScreenCutout: Equatable {
    /// A floating island that starts a few points below the screen's top edge.
    case island(CGSize)
    /// A notch cut flush into the screen's top edge.
    case notch(CGSize)

    /// Anything wider than this is a notch. Islands measure 59pt; the narrowest notch is about 180pt.
    static let islandMaxWidth: CGFloat = 120

    var size: CGSize {
        switch self {
        case .island(let size), .notch(let size): return size
        }
    }

    static func classify(_ size: CGSize) -> ScreenCutout {
        size.width <= islandMaxWidth ? .island(size) : .notch(size)
    }

    /// For previewing other Macs' layouts on this one: `defaults write <bundle id> SimulatedCutout notch`
    /// (a 185pt notch) or `none` (an external display). Delete the key to go back to the real screen.
    static var simulated: String? { UserDefaults.standard.string(forKey: "SimulatedCutout") }

    static func of(_ screen: NSScreen) -> ScreenCutout? {
        switch simulated {
        case "none": return nil
        // As tall as this screen's own cutout, if any, so the real one doesn't poke out below it.
        case "notch": return .notch(CGSize(width: 185, height: max(32, screen.safeAreaInsets.top)))
        default: break
        }
        let height = screen.safeAreaInsets.top
        let left = screen.auxiliaryTopLeftArea
        let right = screen.auxiliaryTopRightArea
        guard height > 0, let left, let right, !left.isEmpty, !right.isEmpty else { return nil }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return classify(CGSize(width: width, height: height))
    }

    /// The cutout's horizontal centre, in screen coordinates.
    static func midX(on screen: NSScreen, width: CGFloat) -> CGFloat {
        if simulated != nil { return screen.frame.midX }
        let left = screen.auxiliaryTopLeftArea?.width ?? (screen.frame.width - width) / 2
        return screen.frame.minX + left + width / 2
    }
}

/// How the window is drawn on the current screen.
enum WindowChrome: Equatable {
    /// Liquid Glass (frosted material before macOS 26), floating below the menu bar.
    case glass
    /// A dark bubble that wraps around the screen's island, like Siri: the island stretches out into it.
    case island(CGSize)
    /// The same bubble on a notched screen: flush with the top edge, so the notch grows down into it.
    case notch(CGSize)

    /// The cutout's size, island or notch. Everything that wraps a cutout keys off this.
    var islandSize: CGSize? {
        switch self {
        case .island(let size), .notch(let size): return size
        case .glass: return nil
        }
    }

    var isNotch: Bool {
        if case .notch = self { return true }
        return false
    }

    /// The cutout at the top of the screen, if it has one.
    static func forScreen(_ screen: NSScreen?) -> WindowChrome {
        guard let screen, let cutout = ScreenCutout.of(screen) else { return .glass }
        switch cutout {
        case .island(let size): return .island(size)
        case .notch(let size): return .notch(size)
        }
    }

    static func islandSize(of screen: NSScreen) -> CGSize? {
        ScreenCutout.of(screen)?.size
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
        // A notch reaches the screen's edge, so the bar starts there too and keeps the same text row.
        return isNotch ? islandSize.height + Self.islandTextRow : Self.wrappedHeight(island: islandSize)
    }

    /// Glass floats with shadow room above it; the island bubble starts just below the screen's top edge;
    /// the notch bubble starts at the edge itself, so no strip of menu bar shows above it.
    var topInset: CGFloat {
        switch self {
        case .glass: return WindowMetrics.shadowInset
        case .island: return Self.islandBarTop
        case .notch: return 0
        }
    }

    /// Where the cutout's visible black starts: the island floats a little down; a notch starts at the edge.
    var cutoutTop: CGFloat {
        isNotch ? 0 : Self.islandPillTop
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
        chrome.islandSize == nil ? 0.16 : 0.42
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
