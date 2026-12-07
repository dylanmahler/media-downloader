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
}

/// A dark capsule, styled like the window's island bubble, that the island stretches out into: the
/// island sits in its middle, with the icon and ring to its left and the percent to its right. When done
/// it widens to say what finished, then shrinks back into the island.
struct IslandPillView: View {
    @ObservedObject var state: IslandPillState
    let island: CGSize
    let onOpen: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = IconMotion()

    /// Ring and icon sit this far from the capsule's end, so the ring is concentric with it.
    static let inset: CGFloat = 4
    /// How wide each side of the island is while downloading and once done.
    /// Equal wings either side, so the island stays centred, like a compact Live Activity.
    static let downloadingSide: CGFloat = 52
    static let doneSide: CGFloat = 124

    /// The pill is the island itself widening: the system island's height, from the screen's top edge.
    static func height(for island: CGSize) -> CGFloat { island.height }
    /// The span the system island pill covers (measured: about twice the camera's width). Nothing is drawn in it.
    static func centreWidth(for island: CGSize) -> CGFloat { island.width * 2 }
    static func maxWidth(for island: CGSize) -> CGFloat { centreWidth(for: island) + doneSide * 2 }

    private var height: CGFloat { Self.height(for: island) }
    private var isShown: Bool { state.phase != .hidden }
    private var doneLabel: String? {
        if case .done(let label) = state.phase { return label }
        return nil
    }

    private var side: CGFloat {
        switch state.phase {
        case .hidden: return 0
        case .downloading: return Self.downloadingSide
        case .done: return Self.doneSide
        }
    }

    var body: some View {
        let shape = Capsule(style: .continuous)

        Color.clear
            // Grows from the system's island pill, a little below the screen's top edge, and lands back on it.
            .frame(width: Self.centreWidth(for: island) + side * 2, height: height - WindowChrome.islandPillTop)
            .overlay {
                // Display-linked, so the spin and the ring move every frame rather than on progress ticks.
                TimelineView(.animation(paused: state.phase == .hidden && motion.isAtRest)) { context in
                    let _ = motion.step(time: context.date.timeIntervalSinceReferenceDate, phase: iconPhase,
                                        progress: state.progress, reduceMotion: reduceMotion)
                    content
                }
            }
            .modifier(IslandSurface(shape: shape, fade: .bar, collapsed: !isShown))
            .contentShape(shape)
            .onTapGesture(perform: onOpen)
            .padding(.top, WindowChrome.islandPillTop)
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            // No overshoot, so it never jumps past the island.
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 1), value: state.phase)
            .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        let ring = height - WindowChrome.islandPillTop - Self.inset * 2
        return HStack(spacing: 0) {
            ZStack {
                ProgressRing(progress: state.progress == nil && doneLabel == nil ? nil : motion.progress)
                    .frame(width: ring, height: ring)
                AnimatedAppIcon(motion: motion.pose, showsCheck: doneLabel != nil && motion.settled, size: ring - 12)
                    .frame(width: ring - 12, height: ring - 12)
            }
            .frame(width: ring, height: ring)
            .padding(.leading, Self.inset)
            .frame(width: side, alignment: .leading)

            // The island itself; nothing is drawn under it.
            Color.clear.frame(width: Self.centreWidth(for: island))

            Group {
                if let doneLabel {
                    Text(doneLabel)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .offset(x: -6)))
                } else {
                    // Counts up with the ring instead of jumping on each tick.
                    Text(state.progress == nil ? "…" : "\(Int((motion.progress * 100).rounded()))%")
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.leading, Self.inset * 2)
            .frame(width: side, alignment: .leading)
        }
        .opacity(isShown ? 1 : 0)
    }

    private var iconPhase: IconMotion.Phase {
        switch state.phase {
        case .hidden: return .idle
        case .downloading: return .downloading
        case .done: return .done
        }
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

    /// The screen with an island, if any. On Macs without one the pill never shows.
    private var islandScreen: (NSScreen, CGSize)? {
        for screen in NSScreen.screens {
            if let size = WindowChrome.islandSize(of: screen) { return (screen, size) }
        }
        return nil
    }

    var isAvailable: Bool { islandScreen != nil }

    func showDownloading() {
        guard let (screen, island) = islandScreen else { return }
        hideWork?.cancel()
        let panel = makePanel(screen: screen, island: island)
        state.progress = nil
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
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makePanel(screen: NSScreen, island: CGSize) -> NSPanel {
        // Room for the widest pill plus its shadow.
        let size = NSSize(width: IslandPillView.maxWidth(for: island) + 80, height: IslandPillView.height(for: island) + 40)
        let left = screen.auxiliaryTopLeftArea?.width ?? (screen.frame.width - island.width) / 2
        let midX = screen.frame.minX + left + island.width / 2
        let frame = NSRect(x: midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)

        if let panel {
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
        let host = NSHostingView(rootView: IslandPillView(state: state, island: island) { [weak self] in
            self?.hide()
            self?.onOpen()
        })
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
        if status.hasPrefix("Downloaded") { return "Copied" }
        return "Couldn't download"
    }
}

private final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
