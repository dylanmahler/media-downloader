import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var presentation: WindowPresentation
    /// Reports the height the content needs, so the window can fit it instead of leaving dead space.
    var onContentHeightChange: (CGFloat) -> Void = { _ in }
    /// Hides the window and hands focus back to the previous app.
    var onHide: () -> Void = {}
    @State private var inputAppeared = false
    @State private var trimAppeared = false
    @State private var historyAppeared = false
    /// Island chrome only: the black surface is the island's size until this springs it open.
    @State private var islandExpanded = false
    @State private var displayedTrimSession: ActiveTrimSession?
    @State private var transitionGeneration = 0
    @State private var historySelectionIndex: Int?
    @State private var keyboardScrollIndex: Int?
    @State private var trimPlaybackCommand = 0
    @State private var copiedHistoryItemID: DownloadItem.ID?
    @State private var suppressHistoryHover = false

    private var chrome: WindowChrome { presentation.chrome }
    private var animates: Bool { !presentation.reduceMotion }

    var body: some View {
        ZStack {
            Color.clear
            MouseMovementMonitor(
                isActive: suppressHistoryHover,
                onMouseMoved: restoreHistoryHover
            )
            .frame(width: 0, height: 0)

            GlassGroup(spacing: 0, isEnabled: chrome.islandSize == nil) {
                VStack(spacing: WindowMetrics.gap) {
                    inputBar

                    if let session = displayedTrimSession {
                        VideoTrimPanelView(
                            session: session,
                            playbackCommand: trimPlaybackCommand,
                            onClose: model.closeTrim,
                            onCopy: model.copyActiveTrim,
                            onSave: model.saveActiveTrim
                        )
                        .id(session.id)
                        .modifier(PanelEntrance(
                            shown: trimAppeared,
                            animates: animates,
                            island: chrome.islandSize != nil,
                            height: WindowMetrics.trimPanelHeight
                        ))
                    }

                    if !model.history.isEmpty {
                        HistoryListView(
                            items: model.history,
                            onCopy: model.copyFile,
                            onReveal: model.revealInFinder,
                            onOpenSource: model.openSourceURL,
                            onDelete: model.deleteHistoryItem,
                            onEdit: model.editTrim,
                            selectedIndex: keyboardScrollIndex,
                            selectedItemID: selectedHistoryItem?.id,
                            copiedItemID: copiedHistoryItemID,
                            onMarkCopied: markHistoryItemCopied,
                            onHoverItem: selectHistoryItemFromHover,
                            suppressHoverHighlight: suppressHistoryHover,
                            chrome: chrome
                        )
                        .modifier(PanelEntrance(
                            shown: historyAppeared,
                            animates: animates,
                            island: chrome.islandSize != nil,
                            height: WindowMetrics.historyPanelHeight(itemCount: model.history.count)
                        ))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            // Room for the shadow around the surfaces, the same on every open side.
            .padding(.top, chrome.topInset)
            .padding(.bottom, WindowMetrics.shadowInset)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { onContentHeightChange(proxy.size.height) }
                        .onChange(of: proxy.size.height) { _, height in onContentHeightChange(height) }
                }
            }
            // Pinned to the top even if the window is briefly shorter than the content, so the bar never
            // slides up off the screen.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        }
        .environment(\.colorScheme, chrome.islandSize == nil ? colorSchemeFromSystem : .dark)
        .onAppear {
            installKeyboardRouter()
        }
        .onChange(of: presentation.openCount) { _, _ in
            installKeyboardRouter()
            runOpenAnimation()
            focusInputField()
        }
        .onChange(of: presentation.isOpen) { _, isOpen in
            if !isOpen { runCloseAnimation() }
        }
        .onReceive(model.$activeTrimSession) { session in
            runTrimModeTransition(to: session)
        }
        .onChange(of: model.history.count) { _, _ in
            normalizeHistorySelection()
            installKeyboardRouter()
        }
        .onChange(of: historySelectionIndex) { _, _ in
            installKeyboardRouter()
        }
        .onChange(of: displayedTrimSession?.id) { _, _ in
            installKeyboardRouter()
        }
        .animation(.easeOut(duration: 0.16), value: model.history)
    }

    @Environment(\.colorScheme) private var colorSchemeFromSystem

    private var inputField: some View {
        DownloadInputView(
            text: $model.inputText,
            isDownloading: model.isDownloading,
            progress: model.downloadProgress,
            folderName: URL(fileURLWithPath: model.downloadFolderPath).lastPathComponent,
            onSubmit: model.submitInput,
            onPaste: model.handlePasteCandidate,
            onChooseFolder: model.chooseDownloadFolder,
            onClearHistory: model.clearHistory,
            onOpenSettings: model.showSettings,
            onFocusHistory: focusFirstHistoryItem,
            chrome: chrome
        )
    }

    @ViewBuilder
    private var inputBar: some View {
        if let island = chrome.islandSize {
            // Starts as the island itself, then stretches out sideways (and a little down) to wrap it.
            let expanded = islandExpanded || !animates
            // A capsule round an island; square on top on a notch, so no menu bar shows in its upper corners.
            let shape = CutoutBarShape(flatTop: chrome.isNotch)
            Color.clear
                .frame(
                    width: expanded ? chrome.contentWidth : island.width,
                    height: expanded ? chrome.barHeight : island.height - chrome.cutoutTop
                )
                // The field rides inside the growing bubble and is clipped to it.
                .overlay {
                    ZStack {
                        // The cover stays on the island while the bubble's top drops below the screen edge.
                        IslandCover(island: island)
                            .offset(y: expanded ? -chrome.topInset : -chrome.cutoutTop)
                        inputField
                            .opacity(inputAppeared ? 1 : 0)
                            // Full size, resolving in only once the bar is nearly out, so no edge clips it.
                            .blur(radius: inputAppeared || !animates ? 0 : 4)
                    }
                }
                .modifier(IslandSurface(shape: shape, fade: .bar, collapsed: !expanded))
                // Collapsed, it sits exactly on the system's island pill, so the growth starts from it
                // rather than jumping above it.
                .offset(y: expanded ? 0 : chrome.cutoutTop - chrome.topInset)
                .frame(width: chrome.contentWidth, height: chrome.barHeight, alignment: .top)
        } else {
            inputField
                // Fades in place: no scale, so the glass bar's edges don't creep outward as it appears.
                .modifier(EntranceEffect(shown: inputAppeared, animates: animates, travel: 0, scale: 1))
        }
    }

    private var selectedHistoryItem: DownloadItem? {
        guard let historySelectionIndex, model.history.indices.contains(historySelectionIndex) else {
            return nil
        }

        return model.history[historySelectionIndex]
    }

    /// Open: the bar springs in (out of the island where there is one), then the panels follow a beat later.
    private func runOpenAnimation() {
        let generation = nextTransitionGeneration()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            islandExpanded = false
            inputAppeared = false
            trimAppeared = false
            historyAppeared = false
        }

        guard animates else {
            withAnimation(.easeOut(duration: 0.18)) {
                islandExpanded = true
                inputAppeared = true
                trimAppeared = displayedTrimSession != nil
                historyAppeared = true
            }
            return
        }

        let isIsland = chrome.islandSize != nil
        // Island: grows out of the island without overshooting, settling in about 0.3s.
        let spring = isIsland
            ? Animation.spring(response: 0.36, dampingFraction: 1)
            : Animation.spring(response: 0.38, dampingFraction: 0.84)
        DispatchQueue.main.async {
            guard transitionGeneration == generation else { return }
            withAnimation(spring) { islandExpanded = true }
            // The text waits until the bar is about nine-tenths out.
            withAnimation(isIsland ? .easeOut(duration: 0.14).delay(0.24) : spring) { inputAppeared = true }
            // Island: the panels resolve out of a blur once the bar has mostly landed, like Siri's results.
            let reveal = isIsland ? Animation.spring(response: 0.35, dampingFraction: 0.85) : spring
            withAnimation(reveal.delay(isIsland ? 0.26 : 0.04)) {
                trimAppeared = displayedTrimSession != nil
            }
            withAnimation(reveal.delay(isIsland ? 0.28 : 0.06)) { historyAppeared = true }
        }
    }

    /// Close: the quick reverse. The window orders out once it finishes.
    private func runCloseAnimation() {
        _ = nextTransitionGeneration()
        historySelectionIndex = nil
        keyboardScrollIndex = nil
        suppressHistoryHover = false
        guard chrome.islandSize != nil else {
            withAnimation(.easeIn(duration: 0.11)) {
                historyAppeared = false
                trimAppeared = false
                inputAppeared = false
            }
            return
        }
        // Island, as Siri's: all at once, the panels dissolve, the text fades early, and the bar shrinks
        // in width and height back into the island.
        withAnimation(.easeIn(duration: 0.14)) {
            historyAppeared = false
            trimAppeared = false
        }
        // The text goes first, before the bar narrows onto it.
        withAnimation(.easeIn(duration: 0.08)) { inputAppeared = false }
        withAnimation(.spring(response: 0.26, dampingFraction: 1).delay(0.06)) {
            islandExpanded = false
        }
    }

    private func runTrimModeTransition(to session: ActiveTrimSession?) {
        guard session != nil || displayedTrimSession != nil else {
            return
        }

        let generation = nextTransitionGeneration()

        if let session, displayedTrimSession != nil {
            var transaction = Transaction()
            transaction.disablesAnimations = true

            withTransaction(transaction) {
                displayedTrimSession = session
                trimAppeared = true
                historyAppeared = true
            }

            return
        }

        withAnimation(.easeOut(duration: 0.12)) {
            historyAppeared = false
        }

        if session == nil {
            withAnimation(.easeOut(duration: 0.14)) {
                trimAppeared = false
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                guard transitionGeneration == generation else { return }
                displayedTrimSession = nil

                withAnimation(.easeOut(duration: 0.22)) {
                    historyAppeared = true
                }
            }

            return
        }

        withAnimation(.easeOut(duration: 0.12)) {
            trimAppeared = false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            guard transitionGeneration == generation else { return }

            displayedTrimSession = session
            withAnimation(.easeOut(duration: 0.2)) {
                trimAppeared = true
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            guard transitionGeneration == generation else { return }

            withAnimation(.easeOut(duration: 0.22)) {
                historyAppeared = true
            }
        }
    }

    private func nextTransitionGeneration() -> Int {
        transitionGeneration += 1
        return transitionGeneration
    }

    private func focusFirstHistoryItem() {
        guard !model.history.isEmpty else { return }
        historySelectionIndex = 0
        keyboardScrollIndex = 0
        suppressHistoryHover = true
    }

    private func selectPreviousHistoryItem() {
        guard !model.history.isEmpty else {
            historySelectionIndex = nil
            keyboardScrollIndex = nil
            return
        }

        let index = max((historySelectionIndex ?? 0) - 1, 0)
        historySelectionIndex = index
        keyboardScrollIndex = index
        suppressHistoryHover = true
    }

    private func selectNextHistoryItem() {
        guard !model.history.isEmpty else {
            historySelectionIndex = nil
            keyboardScrollIndex = nil
            return
        }

        let index = min((historySelectionIndex ?? 0) + 1, model.history.count - 1)
        historySelectionIndex = index
        keyboardScrollIndex = index
        suppressHistoryHover = true
    }

    private func selectHistoryItemFromHover(_ id: DownloadItem.ID) {
        guard !suppressHistoryHover else { return }
        guard let index = model.history.firstIndex(where: { $0.id == id }) else { return }
        historySelectionIndex = index
    }

    private func copySelectedHistoryItem() {
        guard let selectedHistoryItem else { return }
        model.copyFile(selectedHistoryItem)
        markHistoryItemCopied(selectedHistoryItem.id)
    }

    private func editSelectedHistoryItem() {
        guard let selectedHistoryItem else { return }
        model.editTrim(selectedHistoryItem)
    }

    private func markHistoryItemCopied(_ id: DownloadItem.ID) {
        copiedHistoryItemID = id

        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if copiedHistoryItemID == id {
                copiedHistoryItemID = nil
            }
        }
    }

    private func normalizeHistorySelection() {
        guard let historySelectionIndex else { return }

        if model.history.isEmpty {
            self.historySelectionIndex = nil
            keyboardScrollIndex = nil
        } else if historySelectionIndex >= model.history.count {
            self.historySelectionIndex = model.history.count - 1
            keyboardScrollIndex = min(keyboardScrollIndex ?? model.history.count - 1, model.history.count - 1)
        } else if let keyboardScrollIndex, keyboardScrollIndex >= model.history.count {
            self.keyboardScrollIndex = model.history.count - 1
        }
    }

    private func focusInputField() {
        historySelectionIndex = nil
        keyboardScrollIndex = nil
        suppressHistoryHover = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            guard let contentView = NSApp.keyWindow?.contentView,
                  let input = findInputField(in: contentView) else {
                return
            }

            NSApp.keyWindow?.makeFirstResponder(input)
        }
    }

    private func findInputField(in view: NSView) -> PastingTextField? {
        if let field = view as? PastingTextField {
            return field
        }

        for subview in view.subviews {
            if let field = findInputField(in: subview) {
                return field
            }
        }

        return nil
    }

    private func restoreHistoryHover() {
        suppressHistoryHover = false
    }

    private func installKeyboardRouter() {
        KeyboardEventRouter.shared.handler = { event in
            handleKeyboardEvent(event)
        }
    }

    private func handleKeyboardEvent(_ event: NSEvent) -> Bool {
        if event.keyCode == 49, displayedTrimSession != nil {
            trimPlaybackCommand += 1
            return true
        }

        if event.keyCode == 48 {
            if historySelectionIndex == nil {
                guard !model.history.isEmpty else { return false }
                focusFirstHistoryItem()
            } else {
                focusInputField()
            }
            return true
        }

        if model.hotKeyShortcut(for: .activateApp).matches(event) {
            focusInputField()
            return true
        }

        guard historySelectionIndex != nil else { return false }

        if model.hotKeyShortcut(for: .copy).matches(event) {
            copySelectedHistoryItem()
            return true
        }

        if model.hotKeyShortcut(for: .openTrim).matches(event) {
            editSelectedHistoryItem()
            return true
        }

        switch event.keyCode {
        case 126 where event.modifierFlags.shortcutModifiers.isEmpty:
            selectPreviousHistoryItem()
        case 125 where event.modifierFlags.shortcutModifiers.isEmpty:
            selectNextHistoryItem()
        default:
            return false
        }

        return true
    }
}

private struct MouseMovementMonitor: NSViewRepresentable {
    let isActive: Bool
    let onMouseMoved: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.update(isActive: isActive, onMouseMoved: onMouseMoved)
        context.coordinator.installMonitorIfNeeded()
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(isActive: isActive, onMouseMoved: onMouseMoved)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class Coordinator {
        private var monitor: Any?
        private var isActive = false
        private var onMouseMoved: () -> Void = {}

        deinit {
            removeMonitor()
        }

        func update(isActive: Bool, onMouseMoved: @escaping () -> Void) {
            self.isActive = isActive
            self.onMouseMoved = onMouseMoved
        }

        func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                guard let self else { return event }
                if isActive {
                    onMouseMoved()
                }
                return event
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

final class KeyboardEventRouter {
    static let shared = KeyboardEventRouter()

    var handler: ((NSEvent) -> Bool)?

    private init() {}

    func handle(_ event: NSEvent) -> Bool {
        handler?(event) ?? false
    }
}

/// How a panel under the bar comes and goes. Both chromes add and remove it in place; so the Liquid Glass materialises in place under the bar like Siri's results: live glass
/// ignores opacity and blur, so fading it would pop it in whole. Its space stays reserved either way, so
/// the window never changes height mid-animation.
private struct PanelEntrance: ViewModifier {
    let shown: Bool
    let animates: Bool
    let island: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        if island {
            ZStack(alignment: .top) {
                Color.clear.frame(height: height)
                if shown {
                    materializing(content)
                        .transition(animates ? .opacity.combined(with: .scale(scale: 0.98, anchor: .top)) : .opacity)
                }
            }
        } else {
            // Glass: inserted in its reserved space and faded, never scaled or lifted. Live glass ignores
            // opacity, so moving the content inside it read as the layout shifting under a still pane.
            ZStack(alignment: .top) {
                Color.clear.frame(height: height)
                if shown {
                    materializing(content)
                        .transition(.opacity)
                }
            }
        }
    }

    @ViewBuilder
    private func materializing(_ content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffectTransition(.materialize)
        } else {
            content
        }
    }
}

/// Fades and lifts a surface in; with Reduce Motion it only fades.
private struct EntranceEffect: ViewModifier {
    let shown: Bool
    let animates: Bool
    var travel: CGFloat = 12
    var blur: CGFloat = 4
    var scale: CGFloat = 0.97

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || !animates ? 1 : scale, anchor: .top)
            .offset(y: shown || !animates ? 0 : -travel)
            .blur(radius: shown || !animates ? 0 : blur)
    }
}
