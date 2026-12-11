import AppKit
import Combine
import SwiftUI
import UserNotifications

@main
enum MediaDownloaderApp {
    private static var delegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        Self.delegate = delegate
        app.delegate = delegate
        // Lives in the menu bar, not the Dock.
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private let presentation = WindowPresentation()
    private var escapeMonitor: Any?
    private let islandPill = IslandPillController()
    private var pillProgressObserver: AnyCancellable?
    private var pendingHide: DispatchWorkItem?
    private let preferences = PreferencesStore()
    private var window: SpotlightWindow?
    private var setupWindow: SpotlightWindow?
    private var dependencyStatus = DependencyChecker.check()
    private let forceSetupWindow = ProcessInfo.processInfo.arguments.contains("--show-dependency-setup")
    private var didPassForcedSetup = false
    private lazy var activationHotKey = GlobalHotKeyManager { [weak self] in
        self?.presentReadyWindow(activate: true)
    }
    private var hotKeyObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var autoDownloadObserver: NSObjectProtocol?
    private var updateTimer: Timer?
    private var statusItem: NSStatusItem?
    private var downloadingObserver: AnyCancellable?
    private lazy var clipboardWatcher = ClipboardLinkWatcher { [weak self] url in
        self?.model.downloadCopiedLink(url)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        installEscapeMonitor()
        islandPill.onOpen = { [weak self] in self?.presentReadyWindow(activate: true) }
        pillProgressObserver = model.$downloadProgress
            .receive(on: RunLoop.main)
            .sink { [weak self] progress in self?.islandPill.update(progress: progress) }
        model.onCopiedLinkStarted = { [weak self] _ in
            guard let self, self.window?.isVisible != true else { return }
            self.islandPill.showDownloading()
        }
        model.onCopiedLinkFinished = { [weak self] title, message in
            guard let self else { return }
            // The pill says it on any screen (island, notch or floating); a notification only if it never showed.
            if self.islandPill.state.phase == .downloading {
                self.islandPill.finish(label: IslandPillController.label(forStatus: message))
            } else if self.window?.isVisible != true {
                self.notify(title: message, body: title)
            }
        }
        model.onWillShowSettings = { [weak self] in
            guard let self else { return }
            pendingHide?.cancel()
            pendingHide = nil
            presentation.close()
            window?.orderOut(nil)
        }
        model.isIdleForUpdate = { [weak self] in
            guard let self else { return false }
            let onScreen = [window, setupWindow].contains { $0?.isVisible == true }
            return !onScreen && pendingHide == nil && !model.isSettingsVisible
        }
        // Quiet update checks while the app sits in the menu bar; the model spaces them out.
        let updateTimer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.checkForUpdates(manual: false) }
        }
        updateTimer.tolerance = 5 * 60
        RunLoop.main.add(updateTimer, forMode: .common)
        self.updateTimer = updateTimer
        if preferences.autoDownloadCopiedLinks {
            clipboardWatcher.start()
        }
        autoDownloadObserver = NotificationCenter.default.addObserver(
            forName: .mediaDownloaderAutoDownloadDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyAutoDownloadPreference()
            }
        }
        model.updateYtDlp(manual: false)
        activationHotKey.registerActivationHotKey(preferences.hotKeyShortcut(for: .activateApp))
        hotKeyObserver = NotificationCenter.default.addObserver(
            forName: .mediaDownloaderHotKeysDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard notification.object as? HotKeyAction == .activateApp else { return }

            Task { @MainActor [weak self] in
                self?.updateActivationHotKey()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor [weak self] in
                self?.screenParametersChanged()
            }
        }
        if CommandLine.arguments.contains(AppUpdateInstaller.relaunchArgument) {
            // Relaunched by a background update: stay in the menu bar, just say what happened.
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            notify(title: "Media Downloader updated", body: version.isEmpty ? "" : "Now on v\(version).")
        } else {
            presentReadyWindow(activate: true)
        }
    }

    /// A display was plugged in or out, the lid closed, or a resolution changed while the window is open.
    /// If its screen still wants the same chrome, keep it in place there; if the chrome would change
    /// (say the lid closed and it's now on a monitor), close it rather than morph mid-flight. The next
    /// open picks the right chrome for wherever the pointer is.
    private func screenParametersChanged() {
        guard let window, window.isVisible, presentation.isOpen else { return }
        let screen = window.screen ?? currentDisplay()
        guard WindowChrome.forScreen(screen) == presentation.chrome else {
            hideWindow()
            return
        }
        window.setFrame(frame(forHeight: window.frame.height, on: screen), display: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Something can re-activate the app right after Esc hides it; reopening then made Esc need two
        // presses. A deliberate open (hotkey, menu bar icon, pill) doesn't come through here.
        if pendingHide != nil { return }
        if let lastHide, Date().timeIntervalSince(lastHide) < Self.reopenGrace { return }
        // Coming back to an open Settings window: don't cover it with the main window.
        if model.isSettingsVisible { return }
        presentReadyWindow(activate: false)
    }

    /// When the window last finished closing via hideWindow (Esc or the menu bar icon).
    private var lastHide: Date?
    private static let reopenGrace: TimeInterval = 1.5

    func applicationDidResignActive(_ notification: Notification) {
        // Dragging a row out into another app can deactivate this one mid-drag; keep the source window.
        guard !FileDragSource.isDragging else { return }
        pendingHide?.cancel()
        pendingHide = nil
        presentation.close()
        window?.orderOut(nil)
        setupWindow?.orderOut(nil)
        model.installReadyUpdateIfIdle()
    }

    /// Esc is caught before the text field or SwiftUI can swallow it, so one press always acts:
    /// it closes the trim panel if one is open, otherwise hides the window.
    private func installEscapeMonitor() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.modifierFlags.shortcutModifiers.isEmpty,
                  let window = self.window, event.window === window else {
                return event
            }
            if self.model.activeTrimSession != nil {
                self.model.closeTrim()
            } else {
                self.hideWindow()
            }
            return nil
        }
    }

    /// Plays the close animation, then orders the window out and hands focus back to the previous app.
    private func hideWindow() {
        guard let window, window.isVisible, pendingHide == nil else { return }
        presentation.close()
        let delay = presentation.reduceMotion ? 0.1 : presentation.closeDuration
        // The island bar ends as a black pill over the system's own island; it dissolves into it over the
        // last beat rather than vanishing in one frame.
        let dissolve = presentation.chrome.islandSize == nil ? 0 : 0.1
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = dissolve
                window.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.pendingHide != nil else { return }
                self.pendingHide = nil
                self.lastHide = Date()
                window.orderOut(nil)
                window.alphaValue = 1
                NSApp.hide(nil)
                self.model.installReadyUpdateIfIdle()
            })
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay - dissolve, execute: work)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentReadyWindow(activate: true)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func presentReadyWindow(activate: Bool) {
        dependencyStatus = DependencyChecker.check()

        if dependencyStatus.isSatisfied && (!forceSetupWindow || didPassForcedSetup) {
            setupWindow?.orderOut(nil)
            presentWindow(activate: activate)
        } else {
            window?.orderOut(nil)
            presentSetupWindow(activate: activate)
        }
    }

    private func presentWindow(activate: Bool) {
        pendingHide?.cancel()
        pendingHide = nil
        window?.alphaValue = 1
        islandPill.hide()
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        let window = makeWindowIfNeeded()

        if window.isVisible && presentation.isOpen {
            window.makeKeyAndOrderFront(nil)
        } else {
            // Size and place the window for its final content before it shows, so nothing shifts as it opens.
            let screen = currentDisplay()
            presentation.chrome = WindowChrome.forScreen(screen)
            let height = presentation.chrome.contentHeight(
                historyCount: model.history.count,
                showsTrim: model.activeTrimSession != nil
            )
            let isIsland = presentation.chrome.islandSize != nil
            // Island: above the system's own island, so the bar covers it the way Siri's does.
            window.level = isIsland ? .screenSaver : .normal
            // The island surface is always black, so AppKit controls (the text field) need dark text colours.
            window.appearance = isIsland ? NSAppearance(named: .darkAqua) : nil
            window.setFrame(frame(forHeight: height, on: screen), display: false)
            window.contentView?.layoutSubtreeIfNeeded()
            window.makeKeyAndOrderFront(nil)
            presentation.open()
        }

        if activate {
            NSApp.activate(ignoringOtherApps: true)
        }

        model.checkForUpdates(manual: false)
    }

    private func presentSetupWindow(activate: Bool) {
        let window = makeSetupWindowIfNeeded()
        window.contentView = makeSetupContentView()
        centerWindowOnCurrentDisplay(window)
        window.makeKeyAndOrderFront(nil)

        if activate {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeWindowIfNeeded() -> SpotlightWindow {
        if let window {
            return window
        }

        let windowSize = NSSize(width: Self.windowWidth, height: WindowChrome.glass.contentHeight(historyCount: 0, showsTrim: false))

        let contentView = NSHostingView(
            rootView: ContentView(
                model: model,
                presentation: presentation,
                onContentHeightChange: { [weak self] height in
                    self?.fitWindow(toContentHeight: height)
                },
                onHide: { [weak self] in
                    self?.hideWindow()
                }
            )
            .frame(width: Self.windowWidth)
        )
        contentView.sizingOptions = []
        // The island window overlaps the camera housing; without this its content is laid out inside the
        // housing's safe area and the bar slides off the top of the screen.
        contentView.safeAreaRegions = []

        let window = SpotlightWindow(
            contentRect: NSRect(origin: .zero, size: windowSize),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        window.contentView = contentView
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovableByWindowBackground = false
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace]
        window.title = "Media Downloader"

        self.window = window
        return window
    }

    private func makeSetupWindowIfNeeded() -> SpotlightWindow {
        if let setupWindow {
            return setupWindow
        }

        let window = SpotlightWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovableByWindowBackground = true
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace]
        window.title = "Media Downloader Setup"

        self.setupWindow = window
        return window
    }

    private func makeSetupContentView() -> NSView {
        NSHostingView(
            rootView: DependencySetupView(
                status: dependencyStatus,
                onCopyPrompt: copyInstallPrompt,
                onCheckAgain: checkDependenciesAgain
            )
            .frame(width: 520, height: 360)
        )
    }

    private func copyInstallPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(DependencyChecker.installPrompt, forType: .string)
    }

    private func checkDependenciesAgain() {
        dependencyStatus = DependencyChecker.check()

        if dependencyStatus.isSatisfied {
            didPassForcedSetup = true
            setupWindow?.orderOut(nil)
            presentWindow(activate: true)
        } else {
            presentSetupWindow(activate: true)
        }
    }

    private func centerWindowOnCurrentDisplay(_ window: NSWindow) {
        let visibleFrame = currentDisplayVisibleFrame()
        let windowSize = window.frame.size
        window.setFrameOrigin(NSPoint(
            x: visibleFrame.midX - windowSize.width / 2,
            y: visibleFrame.midY - windowSize.height / 2
        ))
    }

    private func currentDisplay() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
    }

    private func currentDisplayVisibleFrame() -> NSRect {
        currentDisplay()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 1060)
    }

    /// The panels plus the shadow inset on each side.
    private static let windowWidth: CGFloat = WindowMetrics.contentWidth + WindowMetrics.shadowInset * 2

    /// Island or notch chrome: fused to the top edge, centred on the cutout.
    /// Glass: Spotlight-style, top edge a fifth of the way down. Either way it grows downward.
    private func frame(forHeight height: CGFloat, on screen: NSScreen?) -> NSRect {
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 900, height: 1060)
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        let width = Self.windowWidth
        let height = min(ceil(height), screenFrame.height)

        if presentation.chrome.islandSize != nil, let screen {
            let islandWidth = presentation.chrome.islandSize?.width ?? 0
            let islandMidX = ScreenCutout.midX(on: screen, width: islandWidth)
            return NSRect(x: islandMidX - width / 2, y: screenFrame.maxY - height, width: width, height: height)
        }

        let top = visibleFrame.maxY - visibleFrame.height * 0.2
        return NSRect(x: visibleFrame.midX - width / 2, y: top - height, width: width, height: height)
    }

    private var pendingShrink: DispatchWorkItem?

    /// Keeps the window exactly as tall as its content, with the top edge fixed.
    /// Growth applies at once; shrinking waits for the outgoing view to fade so it isn't clipped.
    private func fitWindow(toContentHeight height: CGFloat) {
        guard let window else { return }
        pendingShrink?.cancel()
        pendingShrink = nil

        let screenHeight = window.screen?.frame.height ?? currentDisplayVisibleFrame().height
        // Never shorter than the layout the chrome asks for, so the shadow below the panels is not cut off
        // while a panel is still materialising.
        let expected = presentation.chrome.contentHeight(
            historyCount: model.history.count,
            showsTrim: model.activeTrimSession != nil
        )
        let target = min(ceil(max(height, expected)), screenHeight)
        let apply = { [weak window] in
            guard let window, abs(window.frame.height - target) > 0.5 else { return }
            var frame = window.frame
            frame.origin.y = frame.maxY - target
            frame.size.height = target
            window.setFrame(frame, display: true)
        }

        if target >= window.frame.height {
            apply()
        } else {
            let work = DispatchWorkItem(block: apply)
            pendingShrink = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.statusImage(downloading: false)
            button.toolTip = "Media Downloader"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        // Fill the icon while a download is running.
        downloadingObserver = model.$isDownloading
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] downloading in
                self?.statusItem?.button?.image = Self.statusImage(downloading: downloading)
            }
    }

    private static func statusImage(downloading: Bool) -> NSImage? {
        let image = NSImage(
            systemSymbolName: downloading ? "arrow.down.circle.fill" : "arrow.down.circle",
            accessibilityDescription: downloading ? "Media Downloader, downloading" : "Media Downloader"
        )
        image?.isTemplate = true
        return image
    }

    /// Click toggles the window; right-click (or Control/Option-click) opens the menu.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if event?.type == .rightMouseUp || flags.contains(.control) || flags.contains(.option) {
            showStatusMenu()
            return
        }

        let visibleWindow = [window, setupWindow].compactMap { $0 }.first { $0.isVisible }
        if let visibleWindow, NSApp.isActive {
            if visibleWindow === window { hideWindow() } else { visibleWindow.orderOut(nil) }
        } else {
            presentReadyWindow(activate: true)
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Media Downloader", action: #selector(openFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",").target = self
        let autoDownload = menu.addItem(
            withTitle: "Auto-download Copied Links",
            action: #selector(toggleAutoDownloadFromMenu),
            keyEquivalent: ""
        )
        autoDownload.target = self
        autoDownload.state = preferences.autoDownloadCopiedLinks ? .on : .off
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Update yt-dlp", action: #selector(updateYtDlpFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "About Media Downloader", action: #selector(showAboutFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Media Downloader", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func openFromMenu() {
        presentReadyWindow(activate: true)
    }

    @objc private func checkForUpdatesFromMenu() {
        NSApp.activate(ignoringOtherApps: true)
        model.checkForUpdates(manual: true)
    }

    @objc private func updateYtDlpFromMenu() {
        presentReadyWindow(activate: true)
        model.updateYtDlp(manual: true)
    }

    @objc private func toggleAutoDownloadFromMenu() {
        preferences.autoDownloadCopiedLinks.toggle()
    }

    private func applyAutoDownloadPreference() {
        if preferences.autoDownloadCopiedLinks {
            clipboardWatcher.start()
        } else {
            clipboardWatcher.stop()
        }
    }

    /// Background downloads finish without the window, so say so with a notification.
    private func notify(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    @objc private func showAboutFromMenu() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func openSettingsFromMenu() {
        NSApp.activate(ignoringOtherApps: true)
        model.showSettings()
    }

    private func updateActivationHotKey() {
        activationHotKey.registerActivationHotKey(preferences.hotKeyShortcut(for: .activateApp))
    }
}

final class SpotlightWindow: NSWindow {
    /// Borderless and allowed over the menu bar, so the island chrome can sit flush with the top edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, KeyboardEventRouter.shared.handle(event) {
            return
        }

        super.sendEvent(event)
    }
}
