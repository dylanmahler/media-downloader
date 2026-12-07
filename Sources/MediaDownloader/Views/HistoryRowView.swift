import AppKit
import SwiftUI

struct HistoryRowView: View {
    let item: DownloadItem
    let isKeyboardSelected: Bool
    let copySucceeded: Bool
    let suppressHoverHighlight: Bool
    let onCopy: () -> Void
    let onMarkCopied: () -> Void
    let onReveal: () -> Void
    let onOpenSource: () -> Void
    let onDelete: () -> Void
    let onEdit: () -> Void
    let onHoverChange: (Bool) -> Void
    @State private var isHovering = false
    @State private var fileDrag = FileDragSource()
    @State private var isHoveringThumbnail = false
    @State private var isDraggingFile = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(path: item.thumbnailPath, isLifted: isHoveringThumbnail && !isDraggingFile)
                .frame(width: WindowMetrics.thumbnailHeight * 4 / 3, height: WindowMetrics.thumbnailHeight)
                // The thumbnail is the handle: it lifts off the row on hover to say "pick me up",
                // and sinks back while its copy is out under the pointer.
                .scaleEffect(reduceMotion ? 1 : thumbnailScale)
                .offset(y: reduceMotion || !isHoveringThumbnail || isDraggingFile ? 0 : -1)
                .opacity(isDraggingFile ? 0.55 : 1)
                .onHover { hovering in
                    isHoveringThumbnail = hovering
                    if hovering { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isHoveringThumbnail)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isDraggingFile)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.sourceURL)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text([item.sourceName, item.contentSummary].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 14)

            HStack(spacing: 4) {
                if item.isTrimmable {
                    IconButton(systemName: "scissors", help: "Edit trim", action: onEdit)
                }
                IconButton(
                    systemName: copySucceeded ? "checkmark" : "doc.on.doc",
                    help: item.shareFileURLs.count > 1 ? "Copy files" : "Copy file",
                    action: copyFile
                )
                MoreIconButton(
                    onReveal: onReveal,
                    onOpenSource: onOpenSource,
                    onDelete: onDelete
                )
            }
            .opacity(isKeyboardSelected ? 1 : 0.72)
        }
        .padding(WindowMetrics.rowPadding)
        .frame(height: WindowMetrics.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: WindowMetrics.rowRadius, style: .continuous)
                .fill(isKeyboardSelected ? Color.primary.opacity(0.055) : Color.clear)
        }
        .contentShape(Rectangle())
        // Drag the row out as the file itself (the GIF when there is one) into Finder, Slack, Claude, etc.
        // An AppKit dragging session puts a plain file URL on the pasteboard, which Chromium/Electron
        // apps accept; SwiftUI's onDrag hands them an item provider they ignore.
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { _ in startFileDrag() }
                .onEnded { _ in fileDrag.reset() }
        )
        .onHover {
            isHovering = $0
            onHoverChange($0)
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isKeyboardSelected)
    }

    private var thumbnailScale: CGFloat {
        if isDraggingFile { return 0.98 }
        return isHoveringThumbnail ? 1.06 : 1
    }

    private func startFileDrag() {
        let urls = item.shareFileURLs
        guard let first = urls.first else { return }
        let thumbnail = item.thumbnailPath.flatMap(NSImage.init(contentsOfFile:))
        fileDrag.begin(
            fileURLs: urls,
            image: thumbnail ?? NSWorkspace.shared.icon(forFile: first.path),
            onStart: { isDraggingFile = true },
            onEnd: { isDraggingFile = false }
        )
    }

    private func copyFile() {
        onCopy()
        onMarkCopied()
    }
}

private struct MoreIconButton: View {
    let onReveal: () -> Void
    let onOpenSource: () -> Void
    let onDelete: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: showMenu) {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovering ? Color.primary.opacity(0.095) : Color.primary.opacity(0.04))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("More")
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovering)
    }

    private func showMenu() {
        guard let contentView = NSApp.keyWindow?.contentView else {
            return
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(actionItem(title: "Open in Finder", systemImage: "folder", action: onReveal))
        menu.addItem(actionItem(title: "Open Link", systemImage: "arrow.up.right.square", action: onOpenSource))
        menu.addItem(.separator())
        menu.addItem(actionItem(title: "Delete", systemImage: "trash", action: onDelete))

        let pointInWindow = NSPoint(
            x: NSEvent.mouseLocation.x - contentView.window!.frame.minX,
            y: NSEvent.mouseLocation.y - contentView.window!.frame.minY
        )
        let pointInView = contentView.convert(pointInWindow, from: nil)
        menu.popUp(positioning: nil, at: pointInView, in: contentView)
    }

    private func actionItem(title: String, systemImage: String, action: @escaping () -> Void) -> NSMenuItem {
        let target = MenuActionTarget(action)
        let item = NSMenuItem(title: title, action: #selector(MenuActionTarget.performAction), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        item.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
        return item
    }
}

private final class MenuActionTarget: NSObject {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    @objc func performAction() {
        action()
    }
}

private struct IconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovering ? Color.primary.opacity(0.095) : Color.primary.opacity(0.04))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovering)
    }
}

private struct ThumbnailView: View {
    let path: String?
    var isLifted = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size

            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                } else {
                    ZStack {
                        Rectangle()
                            .fill(.quaternary)

                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: size.width, height: size.height)
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: WindowMetrics.thumbnailRadius, style: .continuous))
            .overlay {
                // A faint top-lit rim, like light catching the edge of a lifted card.
                RoundedRectangle(cornerRadius: WindowMetrics.thumbnailRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.5
                    )
                    .opacity(isLifted ? 1 : 0)
            }
            .shadow(color: .black.opacity(isLifted ? 0.35 : 0), radius: isLifted ? 8 : 0, y: isLifted ? 4 : 0)
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
    }

    private var image: NSImage? {
        guard let path else { return nil }
        return NSImage(contentsOfFile: path)
    }
}

/// Starts one AppKit dragging session per gesture, carrying the file URL like a drag out of Finder.
/// SwiftUI only tells us a drag began; the session itself starts from the next real mouse-dragged
/// event, caught by a local event monitor, because AppKit needs that event to hand the drag off.
final class FileDragSource: NSObject, NSDraggingSource {
    /// True while a row is being dragged out, so the window doesn't hide as the pointer leaves the app.
    @MainActor static private(set) var isDragging = false

    private var pending: (urls: [URL], image: NSImage)?
    private var monitor: Any?
    private var started = false
    private var onStart: (() -> Void)?
    private var onEnd: (() -> Void)?
    /// The source window's level before the drag. The island window sits above the system's drag
    /// layer, which would draw the drag image underneath it, so it steps down for the drag.
    private weak var sourceWindow: NSWindow?
    private var savedLevel: NSWindow.Level?

    @MainActor
    func begin(fileURLs: [URL], image: NSImage, onStart: @escaping () -> Void = {}, onEnd: @escaping () -> Void = {}) {
        guard !started, pending == nil, !fileURLs.isEmpty else { return }
        pending = (fileURLs, image)
        self.onStart = onStart
        self.onEnd = onEnd
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDragged, let pending = self.pending {
                self.startSession(urls: pending.urls, image: pending.image, event: event)
            } else if event.type == .leftMouseUp {
                self.reset()
            }
            return event
        }
    }

    @MainActor
    private func startSession(urls: [URL], image: NSImage, event: NSEvent) {
        pending = nil
        removeMonitor()
        guard let window = event.window, let view = window.contentView else { return }

        started = true
        Self.isDragging = true
        if window.level > .popUpMenu {
            sourceWindow = window
            savedLevel = window.level
            window.level = .popUpMenu
        }
        onStart?()
        NSCursor.closedHand.set()

        let preview = Self.preview(for: image, count: urls.count)
        let location = view.convert(event.locationInWindow, from: nil)
        let frame = NSRect(
            x: location.x - preview.size.width / 2,
            y: location.y - preview.size.height / 2,
            width: preview.size.width,
            height: preview.size.height
        )
        // One dragging item per file so a post drops all its photos; the first carries the picture.
        let items = urls.enumerated().map { offset, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(frame, contents: offset == 0 ? preview : nil)
            return item
        }
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    /// The thumbnail as a lifted card: rounded, shadowed, and for a post a small stack with its count.
    static func preview(for image: NSImage, count: Int) -> NSImage {
        let card = NSSize(width: 72, height: 54)
        let radius: CGFloat = 8
        let margin: CGFloat = 14
        let layers = min(count, 3)
        let step: CGFloat = 4
        let stack = CGFloat(layers - 1) * step
        let size = NSSize(width: card.width + stack + margin * 2, height: card.height + stack + margin * 2)

        return NSImage(size: size, flipped: true) { _ in
            for layer in (0..<layers).reversed() {
                let origin = NSPoint(x: margin + CGFloat(layer) * step, y: margin + stack - CGFloat(layer) * step)
                let rect = NSRect(origin: origin, size: card)
                let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = .black.withAlphaComponent(0.35)
                shadow.shadowBlurRadius = 8
                shadow.shadowOffset = NSSize(width: 0, height: -4)
                shadow.set()
                NSColor.darkGray.setFill()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()

                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                Self.drawFilling(image, in: rect)
                if layer > 0 {
                    NSColor.black.withAlphaComponent(0.25 * CGFloat(layer)).setFill()
                    rect.fill()
                }
                NSGraphicsContext.restoreGraphicsState()
                NSColor.white.withAlphaComponent(0.18).setStroke()
                let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: radius - 0.25, yRadius: radius - 0.25)
                rim.lineWidth = 0.5
                rim.stroke()
            }

            if count > 1 {
                let text = NSAttributedString(string: "\(count)", attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold).rounded,
                    .foregroundColor: NSColor.white,
                ])
                let badgeHeight: CGFloat = 18
                let badgeWidth = max(badgeHeight, text.size().width + 10)
                let badge = NSRect(
                    x: margin + stack + card.width - badgeWidth / 2 - 2,
                    y: margin - badgeHeight / 2 + 2,
                    width: badgeWidth,
                    height: badgeHeight
                )
                NSColor.systemBlue.setFill()
                NSBezierPath(roundedRect: badge, xRadius: badgeHeight / 2, yRadius: badgeHeight / 2).fill()
                text.draw(at: NSPoint(x: badge.midX - text.size().width / 2, y: badge.midY - text.size().height / 2))
            }
            return true
        }
    }

    private static func drawFilling(_ image: NSImage, in rect: NSRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let scale = max(rect.width / image.size.width, rect.height / image.size.height)
        let drawn = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(
            in: NSRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2, width: drawn.width, height: drawn.height),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high.rawValue]
        )
    }

    @MainActor
    func reset() {
        if !started {
            pending = nil
            removeMonitor()
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        started = false
        MainActor.assumeIsolated {
            Self.isDragging = false
            if let window = sourceWindow, let savedLevel {
                window.level = savedLevel
            }
            sourceWindow = nil
            savedLevel = nil
            onEnd?()
            onEnd = nil
            onStart = nil
        }
    }
}

private extension NSFont {
    var rounded: NSFont {
        guard let descriptor = fontDescriptor.withDesign(.rounded) else { return self }
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }
}
