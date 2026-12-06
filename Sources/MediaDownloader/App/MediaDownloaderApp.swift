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
    private var statusItem: NSStatusItem?
    private var downloadingObserver: AnyCancellable?
    private lazy var clipboardWatcher = ClipboardLinkWatcher { [weak self] url in
        self?.model.downloadCopiedLink(url)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        model.onCopiedLinkFinished = { [weak self] title, message in
            self?.notify(title: message, body: title)
        }
        if preferences.autoDownloadCopiedLinks {
            clipboardWatcher.start()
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
        presentReadyWindow(activate: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        presentReadyWindow(activate: false)
    }

    func applicationDidResignActive(_ notification: Notification) {
        // Dragging a row out into another app can deactivate this one mid-drag; keep the source window.
        guard !FileDragSource.isDragging else { return }
        window?.orderOut(nil)
        setupWindow?.orderOut(nil)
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
        let window = makeWindowIfNeeded()
        centerWindowOnCurrentDisplay(window)
        window.makeKeyAndOrderFront(nil)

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

        let windowSize = preferredWindowSize(for: currentDisplayVisibleFrame())

        let contentView = NSHostingView(
            rootView: ContentView(model: model)
                .frame(width: windowSize.width, height: windowSize.height)
        )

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
        centerWindowOnCurrentDisplay(window)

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

    private func currentDisplayVisibleFrame() -> NSRect {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 1060)
    }

    private func preferredWindowSize(for visibleFrame: NSRect) -> NSSize {
        NSSize(
            width: min(860, max(760, visibleFrame.width - 32)),
            height: min(1060, max(760, visibleFrame.height - 24))
        )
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
            visibleWindow.orderOut(nil)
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
