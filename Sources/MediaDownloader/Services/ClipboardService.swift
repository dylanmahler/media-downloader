import AppKit
import Foundation

enum ClipboardService {
    static func copyFile(_ url: URL) {
        copyFiles([url])
    }

    /// Puts every file on the clipboard, so a paste in Finder, Slack or Messages drops all of them.
    static func copyFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        if urls.count == 1 {
            pasteboard.setString(urls[0].path, forType: .string)
        }
    }
}
