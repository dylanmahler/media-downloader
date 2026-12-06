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

/// A black pill that grows out of the island, fused to the top edge like the island itself.
/// Compact while downloading (icon on the left, percent on the right of the island);
/// it drops a line lower to say what finished, then tucks back in.
struct IslandPillView: View {
    @ObservedObject var state: IslandPillState
    let island: CGSize
    let onOpen: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Width of each side beside the island.
    static let ear: CGFloat = 44
    static let labelHeight: CGFloat = 30

    private var isShown: Bool { state.phase != .hidden }
    private var doneLabel: String? {
        if case .done(let label) = state.phase { return label }
        return nil
    }

    private var size: CGSize {
        switch state.phase {
        case .hidden:
            return island
        case .downloading:
            return CGSize(width: island.width + Self.ear * 2, height: island.height)
        case .done:
            return CGSize(width: island.width + Self.ear * 2 + 72, height: island.height + Self.labelHeight)
        }
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(
            bottomLeadingRadius: min(size.height / 2, 22),
            bottomTrailingRadius: min(size.height / 2, 22),
            style: .continuous
        )

        shape
            .fill(.black)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) { content }
            .clipShape(shape)
            .shadow(color: .black.opacity(isShown ? 0.3 : 0), radius: 14, x: 0, y: 8)
            .contentShape(shape)
            .onTapGesture(perform: onOpen)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.8), value: state.phase)
            .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    ProgressRing(progress: doneLabel != nil ? 1 : state.progress)
                        .frame(width: 30, height: 30)
                    AnimatedAppIcon(phase: iconPhase, size: 20)
                }
                .frame(width: Self.ear)

                Spacer(minLength: island.width)

                Group {
                    if let progress = state.progress, doneLabel == nil {
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                            .contentTransition(.numericText(value: progress))
                    } else if doneLabel == nil {
                        Text("…")
                    }
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: Self.ear)
                .animation(.easeOut(duration: 0.2), value: state.progress)
            }
            .frame(height: island.height)

            if let doneLabel {
                Text(doneLabel)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(height: Self.labelHeight - 6)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .padding(.horizontal, 4)
        .opacity(isShown ? 1 : 0)
    }

    private var iconPhase: AnimatedAppIcon.Phase {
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
                .animation(.spring(response: 0.5, dampingFraction: 0.9), value: progress)
        }
    }
}

/// Owns the pill's window: a click-through-except-the-pill panel at the top of the screen with the island.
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, self.state.phase == .hidden else { return }
                self.panel?.orderOut(nil)
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makePanel(screen: NSScreen, island: CGSize) -> NSPanel {
        let size = NSSize(width: 360, height: island.height + IslandPillView.labelHeight + 40)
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
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: IslandPillView(state: state, island: island) { [weak self] in
            self?.hide()
            self?.onOpen()
        })
        panel.setFrame(frame, display: false)
        self.panel = panel
        return panel
    }

    /// Short label for what a finished copied-link download became.
    static func label(forStatus status: String) -> String {
        if status.hasPrefix("Downloaded GIF") { return "GIF ready · Copied" }
        if status.hasPrefix("Downloaded audio") { return "Audio ready · Copied" }
        if status.hasPrefix("Downloaded") { return "Saved · Copied" }
        return "Couldn't download"
    }
}

private final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
