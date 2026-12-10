import AppKit
import SwiftUI

/// What the island pill is showing for a background (copied-link) download.
final class IslandPillState: ObservableObject {
    enum Phase: Equatable {
        case hidden
        case downloading
        case done(String)
    }

    @Published var phase: Phase = .hidden
    @Published var progress: Double?
    /// True while the pill's panel is ordered in. The pill only animates then: its display-linked timeline
    /// runs every frame, so leaving it running after the panel is gone burns the main thread and GPU for
    /// as long as the app is open.
    @Published var isOnScreen = false
}

/// Where the pill sits, from the screen it shows on.
enum PillPlacement: Equatable {
    /// Grows out of a Dynamic Island: geometry measured on Dylan's Mac, unchanged.
    case island(CGSize)
    /// Grows out of a notch: flush with the screen's top edge, flat on top like the notch itself.
    case notch(CGSize)
    /// No cutout (an external display, or a Mac without one): a floating capsule just below the menu bar.
    case floating

    init(cutout: ScreenCutout?) {
        switch cutout {
        case .island(let size): self = .island(size)
        case .notch(let size): self = .notch(size)
        case nil: self = .floating
        }
    }

    /// The floating capsule's height, close to the island pill's so the content reads the same.
    static let floatingHeight: CGFloat = 32
    /// How far the floating capsule sits below the menu bar.
    static let floatingGap: CGFloat = 6
    /// Room the floating capsule's panel leaves round it for its shadow.
    static let shadowRoom: CGFloat = 20
}

/// A dark capsule, styled like the window's island bubble, that the island stretches out into: the
/// island sits in its middle, with the icon and ring to its left and the percent to its right. When done
/// it widens to say what finished, then shrinks back into the island.
struct IslandPillView: View {
    @ObservedObject var state: IslandPillState
    let placement: PillPlacement
    let onOpen: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = IconMotion()

    /// Ring and icon sit this far from the capsule's end, so the ring is concentric with it.
    static let inset: CGFloat = 5
    /// Space between the island and the icon on its left, and the text on its right.
    static let iconGap: CGFloat = 6
    static let textGap: CGFloat = 8
    /// The system island at rest, measured on screen: 31pt tall from 9pt down to the camera housing's
    /// bottom, and 1pt wider than the camera gap. The system draws it over every window, so the pill
    /// matches it exactly and its outline disappears into ours. (A system Live Activity, such as a screen
    /// recording, widens the island to 116 × 34; apps can't see or cover that.)
    static let islandTop: CGFloat = 9
    /// The pill's top edge. The physical cutout reaches higher than the software island drawn over it
    /// (screenshots only show the latter), so the pill starts near the screen's edge to clear it.
    static let pillTop: CGFloat = 7
    /// How far the pill hangs below the camera cutout, so the cutout's bottom curve sits inside our black.
    static let overhang: CGFloat = 1
    /// Room either side of the island the window allows for, wide enough for the longest label.
    static let maxSide: CGFloat = 150

    /// The pill is the island itself widening: the system island's height, from the screen's top edge.
    static func height(for island: CGSize) -> CGFloat { island.height }
    /// The span the system island pill covers (measured: about twice the camera's width). Nothing is drawn in it.
    static func centreWidth(for island: CGSize) -> CGFloat { island.width + 1 }

    /// The pill's top edge, measured from the top of its panel.
    static func top(for placement: PillPlacement) -> CGFloat {
        switch placement {
        case .island: return pillTop
        case .notch: return 0
        case .floating: return PillPlacement.shadowRoom
        }
    }

    /// The black shape's own height.
    static func capsuleHeight(for placement: PillPlacement) -> CGFloat {
        switch placement {
        case .island(let island): return height(for: island) + overhang - pillTop
        // Hangs just past the notch's bottom edge, so the notch's lower corners sit inside our black.
        case .notch(let notch): return notch.height + overhang
        case .floating: return PillPlacement.floatingHeight
        }
    }

    /// The gap in the middle where the cutout is. Nothing is drawn there.
    static func centreWidth(for placement: PillPlacement) -> CGFloat {
        switch placement {
        case .island(let island): return centreWidth(for: island)
        case .notch(let notch): return notch.width
        case .floating: return 0
        }
    }

    static func maxWidth(for placement: PillPlacement) -> CGFloat { centreWidth(for: placement) + maxSide * 2 }

    private var capsuleHeight: CGFloat { Self.capsuleHeight(for: placement) }
    private var ring: CGFloat { capsuleHeight - Self.inset * 2 }
    private var isShown: Bool { state.phase != .hidden }
    private var doneLabel: String? {
        if case .done(let label) = state.phase { return label }
        return nil
    }

    /// The left wing: the ring in the capsule's end, concentric with it.
    private var leadingWidth: CGFloat { isShown ? Self.inset + ring + Self.iconGap : 0 }

    /// A capsule, except on a notch: the notch's own outline, flaring into the screen's top edge through
    /// concave corners and round below, so it reads as the notch itself widening.
    private var shape: AnyShape {
        if case .notch = placement {
            let radius = capsuleHeight / 2
            return AnyShape(NotchShape(bottomRadius: radius))
        }
        return AnyShape(Capsule(style: .continuous))
    }

    var body: some View {
        let shape = self.shape

        // Both wings are as wide as the wider one, like the island growing on an iPhone, so the pill
        // stays centred on the camera; the panel itself is centred there.
        Group {
            // Display-linked, so the flip and the ring move every frame rather than on progress ticks.
            // Paused by the panel leaving the screen, not by `motion.isAtRest`: `motion` isn't observed, so
            // a pause condition read from it was never re-checked once it settled, and the timeline kept
            // running at the display's refresh rate after every copied-link download.
            TimelineView(.animation(paused: !state.isOnScreen)) { context in
                let _ = motion.step(time: context.date.timeIntervalSinceReferenceDate, phase: iconPhase,
                                    progress: state.progress, reduceMotion: reduceMotion)
                content
            }
            .frame(height: capsuleHeight)
            // Solid black, the island's own fill, so the two read as one shape. No glass or fade.
            .background(shape.fill(.black))
            // Only the floating capsule has nothing to fuse with, so only it gets a shadow to lift it off the page.
            .shadow(color: .black.opacity(placement == .floating && isShown ? 0.25 : 0), radius: 10, y: 4)
            .contentShape(shape)
            .onTapGesture(perform: onOpen)
            // Grows from the system's island pill, a little below the screen's top edge, and lands back on it.
            .padding(.top, Self.top(for: placement))
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        // No overshoot, so it never jumps past the island.
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 1), value: state.phase)
        .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        EqualWings {
            ZStack {
                ProgressRing(progress: state.progress == nil && doneLabel == nil ? nil : motion.progress)
                    .frame(width: ring, height: ring)
                AnimatedAppIcon(motion: motion.pose, showsCheck: doneLabel != nil && motion.showsCheck, size: ring - 8)
                    .frame(width: ring - 8, height: ring - 8)
            }
            .frame(width: ring, height: ring)
            .padding(.leading, Self.inset)
            .frame(width: leadingWidth, alignment: .leading)

            // The island itself; nothing is drawn under it.
            Color.clear.frame(width: Self.centreWidth(for: placement))

            trailing
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, Self.textGap)
                // Text ends as far from the capsule's end as it sits from its top and bottom.
                .padding(.trailing, (capsuleHeight - 16) / 2)
                .frame(width: isShown ? nil : 0, alignment: .leading)
                .clipped()
        }
        .opacity(isShown ? 1 : 0)
    }

    @ViewBuilder
    private var trailing: some View {
        if let doneLabel {
            Text(doneLabel)
                .foregroundStyle(.white)
                .transition(.opacity)
        } else {
            // Counts up with the ring instead of jumping on each tick; sized for "100%" so the pill holds still.
            // Nothing until the first progress arrives; the slot keeps its width so the pill doesn't jump.
            Text("\(Int((motion.progress * 100).rounded()))%")
                .foregroundStyle(.white.opacity(state.progress == nil ? 0 : 0.85))
                .animation(.easeOut(duration: 0.2), value: state.progress == nil)
                .frame(width: 36, alignment: .trailing)
                .transition(.opacity)
        }
    }

    private var iconPhase: IconMotion.Phase {
        switch state.phase {
        case .hidden: return .idle
        case .downloading: return .downloading
        case .done: return .done
        }
    }
}

/// Lays out [leading, island, trailing] with both wings as wide as the wider one: the leading wing's
/// content sits at the left end, the trailing wing's at the right end, and the island stays in the middle.
private struct EqualWings: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        guard sizes.count == 3 else { return .zero }
        let side = max(sizes[0].width, sizes[2].width)
        return CGSize(width: side * 2 + sizes[1].width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let y = bounds.midY
        subviews[0].place(at: CGPoint(x: bounds.minX, y: y), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.midX, y: y), anchor: .center, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: y), anchor: .trailing, proposal: .unspecified)
    }
}

private struct ProgressRing: View {
    let progress: Double?

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.14), lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(progress ?? 0, 0.02))
                .stroke(Color(red: 0.98, green: 0.80, blue: 0.24), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Owns the pill's window: a panel at the top of the screen with the island, clear except for the pill.
@MainActor
final class IslandPillController {
    let state = IslandPillState()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    var onOpen: () -> Void = {}

    static let holdDuration: TimeInterval = 2.2

    /// The screen the pill is on while it shows.
    private var screen: NSScreen?
    private var screenObserver: NSObjectProtocol?

    init() {
        // Displays plugged in or out, the lid closed, or the resolution changed: put the pill back where
        // it belongs, or move it if its screen is gone.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.screenParametersChanged() }
        }
    }

    /// The screen the person is working on: the one under the pointer, like the main window.
    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }

    func showDownloading() {
        guard let screen = Self.activeScreen() else { return }
        hideWork?.cancel()
        self.screen = screen
        let panel = makePanel(screen: screen)
        state.progress = nil
        state.isOnScreen = true
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        DispatchQueue.main.async { self.state.phase = .downloading }
    }

    func update(progress: Double?) {
        guard state.phase == .downloading else { return }
        state.progress = progress
    }

    func finish(label: String) {
        guard state.phase != .hidden else { return }
        state.progress = 1
        state.phase = .done(label)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        scheduleHide(after: Self.holdDuration)
    }

    func hide() {
        scheduleHide(after: 0)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.state.phase = .hidden
            // Once it has landed on the island, dissolve into it rather than vanishing in one frame.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
                guard let self, self.state.phase == .hidden, let panel = self.panel else { return }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.08
                    panel.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self, self.state.phase == .hidden else { return }
                    panel.orderOut(nil)
                    panel.alphaValue = 1
                    self.state.isOnScreen = false
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func screenParametersChanged() {
        guard state.phase != .hidden, let panel else { return }
        // Its screen may have gone (lid closed, display unplugged) or changed shape; re-place it on the
        // same screen if it's still there, otherwise on the one the person is on now.
        let current = screen.flatMap { old in NSScreen.screens.first { $0.displayID == old.displayID } }
        guard let target = current ?? Self.activeScreen() else {
            panel.orderOut(nil)
            state.isOnScreen = false
            return
        }
        screen = target
        _ = makePanel(screen: target)
    }

    /// The pill's panel frame on a screen, and how the pill is drawn there.
    static func layout(on screen: NSScreen) -> (frame: NSRect, placement: PillPlacement) {
        let cutout = ScreenCutout.of(screen)
        let placement = PillPlacement(cutout: cutout)
        // Room for the widest pill plus its shadow.
        let width = IslandPillView.maxWidth(for: placement) + 80
        let height = IslandPillView.top(for: placement) + IslandPillView.capsuleHeight(for: placement) + 40
        let midX: CGFloat
        let top: CGFloat
        switch cutout {
        case .some(let cutout):
            midX = ScreenCutout.midX(on: screen, width: cutout.size.width)
            top = screen.frame.maxY
        case nil:
            // Centred on the screen, just under its menu bar. With the menu bar hidden (full screen),
            // the visible frame reaches the top, so it sits just under the screen's edge instead.
            midX = screen.frame.midX
            top = screen.visibleFrame.maxY - PillPlacement.floatingGap + PillPlacement.shadowRoom
        }
        return (NSRect(x: midX - width / 2, y: top - height, width: width, height: height), placement)
    }

    private func makePanel(screen: NSScreen) -> NSPanel {
        let (frame, placement) = Self.layout(on: screen)
        let rootView = IslandPillView(state: state, placement: placement) { [weak self] in
            self?.hide()
            self?.onOpen()
        }

        if let panel, let host = panel.contentView as? NSHostingView<IslandPillView> {
            host.rootView = rootView
            panel.setFrame(frame, display: false)
            return panel
        }

        let panel = IslandPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above the system's island, like the main window, so the pill covers it.
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: rootView)
        // The panel overlaps the camera housing; without this the pill is laid out inside its safe area.
        host.safeAreaRegions = []
        panel.contentView = host
        panel.setFrame(frame, display: false)
        self.panel = panel
        return panel
    }

    /// Short label for what a finished copied-link download became.
    static func label(forStatus status: String) -> String {
        if status.hasPrefix("Downloaded GIF") { return "GIF copied" }
        if status.hasPrefix("Downloaded audio") { return "Audio copied" }
        // "Downloaded photo and copied." / "Downloaded 4 photos and copied." / "Downloaded 3 files and copied."
        let start = status.index(status.startIndex, offsetBy: 11, limitedBy: status.endIndex) ?? status.endIndex
        if status.hasPrefix("Downloaded "), let range = status.range(of: " and copied"), range.lowerBound > start {
            let what = status[start..<range.lowerBound]
            if what == "photo" { return "Photo copied" }
            if what.hasSuffix(" photos") || what.hasSuffix(" files") { return "\(what) copied" }
        }
        if status.hasPrefix("Downloaded") { return "Copied" }
        return "Couldn't download"
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

private final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
