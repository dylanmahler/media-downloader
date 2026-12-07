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

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(path: item.thumbnailPath)
                .frame(width: WindowMetrics.thumbnailHeight * 4 / 3, height: WindowMetrics.thumbnailHeight)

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

    private func startFileDrag() {
        let urls = item.shareFileURLs
        guard let first = urls.first else { return }
        let thumbnail = item.thumbnailPath.flatMap(NSImage.init(contentsOfFile:))
        fileDrag.begin(fileURLs: urls, image: thumbnail ?? NSWorkspace.shared.icon(forFile: first.path))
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

    @MainActor
    func begin(fileURLs: [URL], image: NSImage) {
        guard !started, pending == nil, !fileURLs.isEmpty else { return }
        pending = (fileURLs, image)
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
        guard let view = event.window?.contentView else { return }

        started = true
        Self.isDragging = true
        let location = view.convert(event.locationInWindow, from: nil)
        let size = NSSize(width: 72, height: 54)
        // One dragging item per file, stacked under the pointer, so a post drops all its photos.
        let items = urls.enumerated().map { offset, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let shift = CGFloat(min(offset, 3)) * 4
            item.setDraggingFrame(
                NSRect(x: location.x - size.width / 2 + shift, y: location.y - size.height / 2 - shift, width: size.width, height: size.height),
                contents: image
            )
            return item
        }
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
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
        MainActor.assumeIsolated { Self.isDragging = false }
    }
}
