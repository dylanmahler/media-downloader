import AppKit
import SwiftUI

/// Settings, in the same dark glass as the bar and the history panel: one borderless surface with its
/// own close button, grouped rows like the history rows, and pill controls. Esc or ⌘W closes it.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(preferences: PreferencesStore, onCheckForUpdates: @escaping () -> Void) {
        let window = SettingsPanelWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: SettingsMetrics.width, height: 400)),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.isOpaque = false
        window.backgroundColor = .clear
        // The window's own shadow follows the rounded surface, so the SwiftUI side draws none.
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        // Always dark: it's dark glass whatever the system appearance, so text must be light.
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.moveToActiveSpace]

        super.init(window: window)
        window.delegate = self

        let root = SettingsView(
            state: SettingsState(preferences: preferences),
            onCheckForUpdates: onCheckForUpdates,
            onClose: { [weak window] in window?.performClose(nil) }
        )
        let hostingView = NSHostingView(rootView: root)
        window.contentView = hostingView
        window.setContentSize(hostingView.fittingSize)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show() {
        guard let window else { return }
        if !window.isVisible {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        // The shadow is traced from the rounded surface, which only exists once it has drawn.
        window.invalidateShadow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
    }
}

/// Borderless, so it needs telling it can take keys, and handles Esc and ⌘W itself.
private final class SettingsPanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }

    override func performClose(_ sender: Any?) {
        // Borderless windows have no close button, so the default performClose beeps instead.
        if delegate?.windowShouldClose?(self) == false { return }
        close()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.shortcutModifiers == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private enum SettingsMetrics {
    static let width: CGFloat = 460
    static let radius: CGFloat = 28
    static let padding: CGFloat = 12
    /// Groups nest inside the surface: radius minus the padding between them.
    static let groupRadius: CGFloat = radius - padding
    static let rowHeight: CGFloat = 48
    static let rowInset: CGFloat = 14
}

private enum SettingsColors {
    static let chipFill = NSColor(calibratedWhite: 1, alpha: 0.1)
    static let chipBorder = NSColor(calibratedWhite: 1, alpha: 0.08)
}

/// The auto-download switch, kept in step with the menu bar item.
@MainActor
private final class SettingsState: ObservableObject {
    let preferences: PreferencesStore
    @Published var autoDownload: Bool
    @Published private(set) var videoFolder: URL
    @Published private(set) var audioFolder: URL
    private var observer: NSObjectProtocol?

    init(preferences: PreferencesStore) {
        self.preferences = preferences
        autoDownload = preferences.autoDownloadCopiedLinks
        videoFolder = preferences.downloadFolder
        audioFolder = preferences.audioFolder
        observer = NotificationCenter.default.addObserver(
            forName: .mediaDownloaderAutoDownloadDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let value = self.preferences.autoDownloadCopiedLinks
                if self.autoDownload != value { self.autoDownload = value }
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    enum Folder { case video, audio }

    func chooseFolder(_ folder: Folder) {
        let current = folder == .video ? preferences.downloadFolder : preferences.audioFolder
        try? FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = current
        panel.prompt = "Choose"
        panel.message = folder == .video ? "Where videos and photos are saved" : "Where audio (.m4a) is saved"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch folder {
        case .video:
            preferences.downloadFolder = url
            videoFolder = url
        case .audio:
            preferences.audioFolder = url
            audioFolder = url
        }
    }

    func reveal(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func setAutoDownload(_ value: Bool) {
        autoDownload = value
        preferences.autoDownloadCopiedLinks = value
    }
}

private struct SettingsView: View {
    @ObservedObject var state: SettingsState
    let onCheckForUpdates: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            SettingsSection(title: "Downloads") {
                SettingsRow(
                    title: "Auto-download copied links",
                    subtitle: "Copy a link from X, TikTok, Instagram, YouTube, SoundCloud or Cosmos and it downloads."
                ) {
                    Toggle("", isOn: Binding(get: { state.autoDownload }, set: state.setAutoDownload))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .accessibilityLabel("Auto-download copied links")
                }
                SettingsDivider()
                FolderRow(title: "Video folder", folder: state.videoFolder,
                          onChange: { state.chooseFolder(.video) }, onReveal: { state.reveal(state.videoFolder) })
                SettingsDivider()
                FolderRow(title: "Audio folder", subtitle: "SoundCloud and other audio-only links. Point Traktor here.",
                          folder: state.audioFolder,
                          onChange: { state.chooseFolder(.audio) }, onReveal: { state.reveal(state.audioFolder) })
            }

            SettingsSection(title: "Shortcuts") {
                ForEach(Array(HotKeyAction.allCases.enumerated()), id: \.element) { index, action in
                    if index > 0 { SettingsDivider() }
                    SettingsRow(title: action.title.replacingOccurrences(of: ":", with: "")) {
                        HotKeyRecorder(
                            shortcut: state.preferences.hotKeyShortcut(for: action),
                            onRecord: { state.preferences.setHotKeyShortcut($0, for: action) }
                        )
                        .frame(width: 124, height: 28)
                    }
                }
            }
        }
        .padding(SettingsMetrics.padding)
        .padding(.bottom, 4)
        .frame(width: SettingsMetrics.width)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(SettingsSurface(shape: RoundedRectangle(cornerRadius: SettingsMetrics.radius, style: .continuous)))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 40, height: 40)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Media Downloader")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(Self.versionText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            PillButton(title: "Check for Updates", action: onCheckForUpdates)
            CircleIconButton(systemName: "xmark", help: "Close", action: onClose)
        }
        .padding(.leading, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private static var versionText: String {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let version, !version.isEmpty else { return "Development build" }
        return version.lowercased().hasPrefix("v") ? version : "v\(version)"
    }
}

/// A small caption over a rounded group of rows, like an inset list.
private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.6))
                .padding(.leading, SettingsMetrics.rowInset)

            VStack(spacing: 0) { content }
                .background {
                    RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                }
        }
    }
}

private struct SettingsRow<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, subtitle == nil ? 0 : 11)
        .frame(minHeight: SettingsMetrics.rowHeight)
    }
}

/// A folder setting: its name (click to show it in Finder) and a Change pill.
private struct FolderRow: View {
    let title: String
    var subtitle: String?
    let folder: URL
    let onChange: () -> Void
    let onReveal: () -> Void

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            HStack(spacing: 8) {
                Button(action: onReveal) {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11))
                        Text(folder.lastPathComponent)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: 130, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(folder.path)

                PillButton(title: "Change", action: onChange)
            }
        }
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 1)
            .padding(.horizontal, SettingsMetrics.rowInset)
    }
}

/// The history rows' button look: a faint rounded fill that brightens on hover.
private struct PillButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(isHovering ? 0.12 : 0.07))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary.opacity(0.85))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovering)
    }
}

private struct CircleIconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 30, height: 30)
                .background {
                    Circle().fill(Color.primary.opacity(isHovering ? 0.12 : 0.07))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovering)
    }
}

/// Liquid Glass on macOS 26 and later, under a dark veil so light text reads over any desktop, light
/// mode included; frosted material before that. A bright rim like the history panel's.
private struct SettingsSurface<S: InsettableShape>: ViewModifier {
    let shape: S

    private static var veil: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.74), location: 0),
                .init(color: .black.opacity(0.62), location: 0.5),
                .init(color: .black.opacity(0.56), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    func body(content: Content) -> some View {
        content
            .background { shape.fill(Self.veil) }
            .modifier(SettingsGlass(shape: shape))
            .clipShape(shape)
            .overlay { shape.strokeBorder(IslandStyle.rim, lineWidth: 1).opacity(0.7) }
    }
}

private struct SettingsGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

/// The AppKit recorder (it needs raw key events) inside the SwiftUI rows.
private struct HotKeyRecorder: NSViewRepresentable {
    let shortcut: HotKeyShortcut
    let onRecord: (HotKeyShortcut) -> Void

    func makeNSView(context: Context) -> HotKeyRecorderButton {
        HotKeyRecorderButton(shortcut: shortcut, onRecord: onRecord)
    }

    func updateNSView(_ nsView: HotKeyRecorderButton, context: Context) {}
}

private final class HotKeyRecorderButton: NSButton {
    private var shortcut: HotKeyShortcut
    private let onRecord: (HotKeyShortcut) -> Void
    private var isRecordingShortcut = false
    private var keyMonitor: Any?
    private let shortcutLabel = NSTextField(labelWithString: "")
    private let closeImageView = NSImageView()

    init(shortcut: HotKeyShortcut, onRecord: @escaping (HotKeyShortcut) -> Void) {
        self.shortcut = shortcut
        self.onRecord = onRecord
        super.init(frame: .zero)
        title = ""
        attributedTitle = NSAttributedString(string: "")
        isBordered = false
        wantsLayer = true
        // A capsule, like the Check for Updates pill (the recorder is 28pt tall).
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        focusRingType = .none
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(startRecording)
        setupContent()
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        removeKeyMonitor()
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    private func setupContent() {
        shortcutLabel.alignment = .center
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false
        shortcutLabel.isEditable = false
        shortcutLabel.isSelectable = false
        shortcutLabel.backgroundColor = .clear

        let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        closeImageView.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfiguration)
        closeImageView.contentTintColor = NSColor.white.withAlphaComponent(0.4)
        closeImageView.imageScaling = .scaleProportionallyDown
        closeImageView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(shortcutLabel)
        addSubview(closeImageView)

        NSLayoutConstraint.activate([
            shortcutLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            shortcutLabel.widthAnchor.constraint(equalToConstant: 78),

            closeImageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeImageView.widthAnchor.constraint(equalToConstant: 12),
            closeImageView.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    @objc private func startRecording() {
        isRecordingShortcut = true
        updateAppearance()
        window?.makeFirstResponder(self)
        installKeyMonitor()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecordingShortcut else {
            super.keyDown(with: event)
            return
        }

        capture(event)
    }

    private func capture(_ event: NSEvent) {
        if event.keyCode == 53 {
            stopRecording()
            return
        }

        guard !Self.modifierOnlyKeyCodes.contains(event.keyCode) else {
            return
        }

        shortcut = HotKeyShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags)
        stopRecording()
        onRecord(shortcut)
    }

    private func updateAppearance() {
        let text = isRecordingShortcut ? "Record shortcut" : shortcut.displayText
        let font = NSFont.systemFont(ofSize: isRecordingShortcut ? 12 : 13, weight: .medium)
        let color = isRecordingShortcut
            ? NSColor.controlAccentColor
            // Explicit white: a dynamic colour with alpha is resolved against the app's appearance (light
            // mode), not the window's, which drew the keys black on the dark chip.
            : NSColor.white.withAlphaComponent(0.92)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center

        shortcutLabel.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
        closeImageView.isHidden = isRecordingShortcut
        layer?.backgroundColor = (isRecordingShortcut
            ? NSColor.controlAccentColor.withAlphaComponent(0.14)
            : SettingsColors.chipFill
        ).cgColor
        layer?.borderColor = (isRecordingShortcut
            ? NSColor.controlAccentColor.withAlphaComponent(0.48)
            : SettingsColors.chipBorder
        ).cgColor
        layer?.borderWidth = 1
    }

    private func stopRecording() {
        isRecordingShortcut = false
        removeKeyMonitor()
        updateAppearance()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, isRecordingShortcut else {
                return event
            }

            capture(event)
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private static let modifierOnlyKeyCodes: Set<UInt16> = [
        54, 55, 56, 57, 58, 59, 60, 61, 62
    ]
}
