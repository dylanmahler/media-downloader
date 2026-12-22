import AppKit
import Foundation

/// Which copied links start a download on their own. Explicit hosts and paths only, so copying
/// a profile, a search page or any other URL does nothing.
enum CopiedLinkDetector {
    static func mediaURL(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = components.host?.lowercased()
        else { return nil }

        for prefix in ["www.", "mobile.", "m."] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
        }
        let parts = components.path.split(separator: "/").map(String.init)

        let isMedia: Bool
        switch host {
        case "x.com", "twitter.com":
            isMedia = parts.count >= 3 && parts[1] == "status"
        case "tiktok.com":
            isMedia = parts.count >= 3 && parts[1] == "video"
        case "vm.tiktok.com", "vt.tiktok.com":
            isMedia = parts.count == 1
        case "instagram.com":
            // instagram.com/p/CODE/, and the newer instagram.com/username/p/CODE/ that sharing now copies.
            let kinds = ["p", "reel", "reels", "tv"]
            isMedia = (parts.count >= 2 && kinds.contains(parts[0]))
                || (parts.count >= 3 && kinds.contains(parts[1]))
        case "youtube.com":
            isMedia = (parts == ["watch"] && components.queryItems?.contains { $0.name == "v" } == true)
                || (parts.count == 2 && parts[0] == "shorts")
        case "youtu.be":
            isMedia = parts.count == 1
        case "soundcloud.com":
            isMedia = parts.count == 2 && !["discover", "search", "you", "stream", "upload"].contains(parts[0])
        case "cosmos.so":
            isMedia = MediaDownloaderService.cosmosElementID(trimmed) != nil
        default:
            isMedia = false
        }
        return isMedia ? trimmed : nil
    }
}

/// Polls the clipboard's change count (cheap) and reports newly copied media links.
@MainActor
final class ClipboardLinkWatcher {
    private let pasteboard: NSPasteboard
    private let onLink: (String) -> Void
    private var lastChangeCount: Int
    private var timer: Timer?

    init(pasteboard: NSPasteboard = .general, onLink: @escaping (String) -> Void) {
        self.pasteboard = pasteboard
        self.onLink = onLink
        lastChangeCount = pasteboard.changeCount
    }

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        // Ignore whatever was already on the clipboard when watching starts.
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func poll() {
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        // Only plain text can be a link. Files (including the app's own copy of a finished download) and
        // images (screenshot tools write big ones, sometimes lazily) are skipped without reading any data.
        guard let types = pasteboard.types,
              types.contains(.string),
              !types.contains(.fileURL),
              !types.contains(.tiff), !types.contains(.png),
              let text = pasteboard.string(forType: .string),
              let url = CopiedLinkDetector.mediaURL(from: text)
        else { return }
        onLink(url)
    }
}
