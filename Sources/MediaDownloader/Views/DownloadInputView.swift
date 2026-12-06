import AppKit
import SwiftUI

struct DownloadInputView: View {
    @Binding var text: String
    let isDownloading: Bool
    var progress: Double? = nil
    let folderName: String
    let onSubmit: () -> Void
    let onPaste: () -> Void
    let onChooseFolder: () -> Void
    let onClearHistory: () -> Void
    let onOpenSettings: () -> Void
    let onFocusHistory: () -> Void
    /// In island chrome the bar's black surface is drawn by the window (it grows out of the island), so this adds none.
    var chrome: WindowChrome = .glass
    @State private var isHovering = false

    var body: some View {
        if chrome.islandSize != nil {
            islandBar
        } else {
            glassBar
        }
    }

    private var field: some View {
        PasteAwareTextField(
            text: $text,
            placeholder: "Paste a link from X, TikTok, Instagram, YouTube…",
            fontSize: chrome.islandSize == nil ? 21 : 19,
            onSubmit: onSubmit,
            onPaste: onPaste,
            onTab: onFocusHistory
        )
    }

    @ViewBuilder
    private var progressIndicator: some View {
        if isDownloading {
            HStack(spacing: 8) {
                if let progress {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.primary.opacity(0.58))
                        .contentTransition(.numericText())
                }

                CircularDownloadIndicator(progress: progress)
                    .frame(width: 24, height: 24)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    private var settingsButton: some View {
        InputSettingsButton(
            folderName: folderName,
            onChooseFolder: onChooseFolder,
            onClearHistory: onClearHistory,
            onOpenSettings: onOpenSettings
        )
        .opacity(isHovering ? 1 : 0)
        .allowsHitTesting(isHovering)
        .animation(.easeOut(duration: 0.14), value: isHovering)
    }

    private var glassBar: some View {
        HStack(spacing: 12) {
            field
                .frame(height: 36)
            progressIndicator
            settingsButton
        }
        .padding(.leading, WindowMetrics.barTextInset)
        .padding(.trailing, WindowMetrics.barInset)
        .frame(width: WindowMetrics.contentWidth, height: WindowMetrics.barHeight)
        .modifier(BarChrome(chrome: chrome))
        .onHover { isHovering = $0 }
    }

    /// The island sits in the middle of the bar, so the field takes the half to its left and the
    /// progress and settings the half to its right. Nothing is drawn under the island itself.
    private var islandBar: some View {
        let height = chrome.barHeight
        let half = (WindowMetrics.contentWidth - chrome.islandCutoutWidth) / 2
        // The settings circle sits concentric with the end of the capsule.
        let buttonInset = (height - WindowMetrics.barButtonSize) / 2
        return HStack(spacing: 0) {
            field
                .frame(height: 26)
                .padding(.leading, height / 2)
                .frame(width: half, alignment: .leading)
            Color.clear
                .frame(width: chrome.islandCutoutWidth)
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                progressIndicator
                settingsButton
            }
            .padding(.trailing, buttonInset)
            .frame(width: half)
        }
        .frame(width: WindowMetrics.contentWidth, height: height)
        .onHover { isHovering = $0 }
    }
}

private struct BarChrome: ViewModifier {
    let chrome: WindowChrome

    func body(content: Content) -> some View {
        if chrome.islandSize != nil {
            content
        } else {
            content.glassSurface(Capsule(style: .continuous))
        }
    }
}

private struct InputSettingsButton: View {
    let folderName: String
    let onChooseFolder: () -> Void
    let onClearHistory: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        Button(action: showMenu) {
            Image(systemName: "gearshape")
                .font(.system(size: 16, weight: .medium))
                .frame(width: WindowMetrics.barButtonSize, height: WindowMetrics.barButtonSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary.opacity(0.58))
        .help("Download folder: \(folderName)")
    }

    private func showMenu() {
        guard let contentView = NSApp.keyWindow?.contentView else {
            return
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(actionItem(title: "Settings", systemImage: "gearshape", action: onOpenSettings))
        menu.addItem(actionItem(title: "Change Folder", systemImage: "folder", action: onChooseFolder))
        menu.addItem(.separator())
        menu.addItem(actionItem(title: "Clear History", systemImage: "trash", action: onClearHistory))

        let pointInWindow = NSPoint(
            x: NSEvent.mouseLocation.x - contentView.window!.frame.minX,
            y: NSEvent.mouseLocation.y - contentView.window!.frame.minY
        )
        let pointInView = contentView.convert(pointInWindow, from: nil)
        menu.popUp(positioning: nil, at: pointInView, in: contentView)
    }

    private func actionItem(title: String, systemImage: String, action: @escaping () -> Void) -> NSMenuItem {
        let target = InputMenuActionTarget(action)
        let item = NSMenuItem(title: title, action: #selector(InputMenuActionTarget.performAction), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        item.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
        return item
    }
}

private final class InputMenuActionTarget: NSObject {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    @objc func performAction() {
        action()
    }
}

/// Spins while there's no percentage (starting, converting); fills clockwise once there is one.
private struct CircularDownloadIndicator: View {
    let progress: Double?
    @State private var rotation: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.12), lineWidth: 2.4)

            Circle()
                .trim(from: progress == nil ? 0.08 : 0, to: progress.map { max($0, 0.02) } ?? 0.74)
                .stroke(
                    Color.primary.opacity(0.72),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                )
                .rotationEffect(.degrees(progress == nil ? rotation : -90))
                .animation(.easeOut(duration: 0.2), value: progress)
        }
        .padding(3)
        .onAppear {
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                rotation = 360
            }
        }
    }
}
