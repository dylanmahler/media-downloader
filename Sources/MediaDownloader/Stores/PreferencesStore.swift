import Foundation

final class PreferencesStore {
    private let downloadFolderKey = "downloadFolderPath"
    private let hotKeyPrefix = "hotKeyShortcut."
    private let audioFolderKey = "audioFolderPath"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var downloadFolder: URL {
        get {
            if let path = defaults.string(forKey: downloadFolderKey), !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }

            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            return downloads
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        }
        set {
            defaults.set(newValue.path, forKey: downloadFolderKey)
        }
    }

    /// Audio-only downloads (.m4a) go here, apart from video, so a DJ app like Traktor can watch it.
    /// Defaults to ~/Music/Media Downloader, inside the Music folder Traktor scans out of the box.
    var audioFolder: URL {
        get {
            if let path = defaults.string(forKey: audioFolderKey), !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return Self.defaultAudioFolder
        }
        set {
            defaults.set(newValue.path, forKey: audioFolderKey)
        }
    }

    static var defaultAudioFolder: URL {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Music", isDirectory: true)
        return music.appendingPathComponent("Media Downloader", isDirectory: true)
    }

    /// Download media links as soon as they're copied. On unless turned off.
    var autoDownloadCopiedLinks: Bool {
        get { defaults.object(forKey: "autoDownloadCopiedLinks") as? Bool ?? true }
        set {
            guard newValue != autoDownloadCopiedLinks else { return }
            defaults.set(newValue, forKey: "autoDownloadCopiedLinks")
            // The menu bar item and Settings both change this; the app starts or stops the watcher.
            NotificationCenter.default.post(name: .mediaDownloaderAutoDownloadDidChange, object: nil)
        }
    }

    func hotKeyShortcut(for action: HotKeyAction) -> HotKeyShortcut {
        let key = hotKeyKey(for: action)
        guard let data = defaults.data(forKey: key),
              let shortcut = try? JSONDecoder().decode(HotKeyShortcut.self, from: data) else {
            return action.defaultShortcut
        }

        return shortcut
    }

    func setHotKeyShortcut(_ shortcut: HotKeyShortcut, for action: HotKeyAction) {
        let key = hotKeyKey(for: action)
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        defaults.set(data, forKey: key)
        NotificationCenter.default.post(name: .mediaDownloaderHotKeysDidChange, object: action)
    }

    private func hotKeyKey(for action: HotKeyAction) -> String {
        hotKeyPrefix + action.rawValue
    }
}
