import AppKit
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published var inputText = ""
    @Published private(set) var history: [DownloadItem] = []
    @Published private(set) var isDownloading = false
    /// 0...1 while yt-dlp is transferring; nil while starting up or converting.
    @Published private(set) var downloadProgress: Double?
    @Published var statusMessage: String?
    @Published var activeTrimSession: ActiveTrimSession?
    @Published private(set) var isCheckingForUpdates = false

    private let preferences = PreferencesStore()
    private let historyStore = HistoryStore()
    private let downloader = MediaDownloaderService()
    private let thumbnailGenerator = ThumbnailGenerator()
    private let trimExporter = TrimExportService()
    private let updateChecker = UpdateChecker()
    private var pasteTask: Task<Void, Never>?
    private var didRunAutomaticUpdateCheck = false
    private var settingsWindowController: SettingsWindowController?

    var downloadFolderPath: String {
        preferences.downloadFolder.path
    }

    init() {
        history = historyStore.load()
    }

    func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = preferences.downloadFolder
        panel.prompt = "Choose"

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        preferences.downloadFolder = url
    }

    func handlePasteCandidate() {
        pasteTask?.cancel()

        let candidate = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URLValidator.looksLikeWebURL(candidate) else {
            return
        }

        pasteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await self?.startDownloadIfNeeded(candidate)
        }
    }

    func submitInput() {
        pasteTask?.cancel()
        Task { [weak self] in
            guard let self else { return }
            await self.startDownloadIfNeeded(self.inputText)
        }
    }

    func copyFile(_ item: DownloadItem) {
        ClipboardService.copyFiles(item.shareFileURLs)
        statusMessage = "Copied \(item.displayName)."
    }

    func revealInFinder(_ item: DownloadItem) {
        NSWorkspace.shared.activateFileViewerSelecting(item.shareFileURLs)
    }

    func openSourceURL(_ item: DownloadItem) {
        guard let url = URL(string: item.sourceURL) else { return }
        NSWorkspace.shared.open(url)
    }

    func deleteHistoryItem(_ item: DownloadItem) {
        history.removeAll { $0.id == item.id }
        historyStore.save(history)

        if activeTrimSession?.item.id == item.id {
            activeTrimSession = nil
        }
    }

    func clearHistory() {
        history.removeAll()
        historyStore.save(history)
        activeTrimSession = nil
    }

    private let ytDlpUpdater = YtDlpUpdater()

    /// Updates yt-dlp in the background. Daily on launch; `manual` forces it and reports the result.
    func updateYtDlp(manual: Bool) {
        if manual {
            statusMessage = "Updating yt-dlp..."
        }

        Task {
            let outcome = await ytDlpUpdater.update(force: manual)
            // A quiet launch check only speaks up when it actually changed something.
            guard manual || outcome.didUpdate, let message = outcome.message, !isDownloading else { return }
            statusMessage = message
        }
    }

    func checkForUpdates(manual: Bool) {
        if !manual {
            guard !didRunAutomaticUpdateCheck else { return }
            didRunAutomaticUpdateCheck = true
        }

        guard !isCheckingForUpdates else { return }

        // Dev and test builds have no version; comparing "0.0.0" against any release would offer to replace them.
        guard let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !currentVersion.isEmpty else {
            if manual {
                presentUpdateError(UpdateCheckError.unversionedBuild)
            }
            return
        }

        isCheckingForUpdates = true

        Task { [weak self] in
            guard let self else { return }

            do {
                let result = try await updateChecker.check(currentVersion: currentVersion)
                let downloadedUpdate: DownloadedUpdate?

                if case .updateAvailable(let update) = result {
                    downloadedUpdate = try await updateChecker.download(update)
                } else {
                    downloadedUpdate = nil
                }

                await MainActor.run {
                    self.isCheckingForUpdates = false
                    self.presentUpdateResult(
                        result,
                        downloadedUpdate: downloadedUpdate,
                        currentVersion: currentVersion,
                        manual: manual
                    )
                }
            } catch {
                await MainActor.run {
                    self.isCheckingForUpdates = false
                    if manual {
                        self.presentUpdateError(error)
                    }
                }
            }
        }
    }

    func showSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                preferences: preferences,
                onCheckForUpdates: { [weak self] in
                    self?.checkForUpdates(manual: true)
                }
            )
        }

        settingsWindowController?.show()
    }

    func hotKeyShortcut(for action: HotKeyAction) -> HotKeyShortcut {
        preferences.hotKeyShortcut(for: action)
    }

    func editTrim(_ item: DownloadItem) {
        guard item.isTrimmable else { return }
        activeTrimSession = ActiveTrimSession(item: item)
    }

    func closeTrim() {
        activeTrimSession = nil
    }

    func saveActiveTrim(_ selection: TrimSelection) async throws -> URL {
        guard let session = activeTrimSession else {
            throw TrimExportError.invalidRange
        }

        if let gifPath = session.item.gifPath {
            // Beside the GIF, not beside its MP4 (kept in the app's own storage).
            let outputURL = await trimExporter.gifSaveURL(for: URL(fileURLWithPath: gifPath), selection: selection)
            return try await trimExporter.exportGIF(sourceURL: session.fileURL, selection: selection, to: outputURL)
        }

        let outputURL = await trimExporter.saveURL(for: session.fileURL, selection: selection)
        return try await trimExporter.exportTrim(
            sourceURL: session.fileURL,
            selection: selection,
            to: outputURL
        )
    }

    func copyActiveTrim(_ selection: TrimSelection) async throws {
        guard let session = activeTrimSession else {
            throw TrimExportError.invalidRange
        }

        if session.item.gifPath != nil {
            let outputURL = try await trimExporter.temporaryURL(for: session.fileURL)
                .deletingPathExtension()
                .appendingPathExtension("gif")
            let gifURL = try await trimExporter.exportGIF(sourceURL: session.fileURL, selection: selection, to: outputURL)
            ClipboardService.copyFile(gifURL)
            return
        }

        let outputURL = try await trimExporter.temporaryURL(for: session.fileURL)
        let trimmedURL = try await trimExporter.exportTrim(
            sourceURL: session.fileURL,
            selection: selection,
            to: outputURL
        )
        ClipboardService.copyFile(trimmedURL)
    }

    private var copiedLinkQueue: [String] = []
    /// Called with the finished status message for downloads started from a copied link.
    var onCopiedLinkFinished: ((String, String) -> Void)?
    var onCopiedLinkStarted: ((String) -> Void)?

    /// A media link was copied anywhere on the Mac: download it in the background.
    func downloadCopiedLink(_ url: String) {
        guard !history.contains(where: { $0.sourceURL == url }), !copiedLinkQueue.contains(url) else { return }
        copiedLinkQueue.append(url)
        guard !isDownloading else { return }
        Task { await drainCopiedLinks() }
    }

    private var isDrainingCopiedLinks = false

    private func drainCopiedLinks() async {
        guard !isDrainingCopiedLinks else { return }
        isDrainingCopiedLinks = true
        defer { isDrainingCopiedLinks = false }
        while !isDownloading, !copiedLinkQueue.isEmpty {
            let url = copiedLinkQueue.removeFirst()
            onCopiedLinkStarted?(url)
            await startDownloadIfNeeded(url)
            let title = history.first(where: { $0.sourceURL == url })?.displayName ?? url
            onCopiedLinkFinished?(title, statusMessage ?? "")
        }
    }

    private func startDownloadIfNeeded(_ rawURL: String) async {
        let sourceURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isDownloading else { return }
        guard URLValidator.looksLikeWebURL(sourceURL) else {
            statusMessage = "Enter a valid URL."
            return
        }

        isDownloading = true
        downloadProgress = nil
        statusMessage = "Downloading..."

        do {
            let result = try await downloader.download(
                sourceURL: sourceURL,
                destinationFolder: preferences.downloadFolder
            ) { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.isDownloading else { return }
                    // At 100% yt-dlp moves on to merging and converting, which has no percentage.
                    // Fragmented streams report a rough early estimate that can dip; only move
                    // backwards when a new stream (e.g. the audio after the video) starts over.
                    if let current = self.downloadProgress, fraction < current, current - fraction < 0.5 {
                        return
                    }
                    self.downloadProgress = fraction < 1 ? fraction : nil
                    self.statusMessage = fraction < 1 ? "Downloading..." : "Converting..."
                }
            }
            downloadProgress = nil
            let thumbnailPath: URL?
            let photo = result.files.first { DownloadItem.photoExtensions.contains($0.pathExtension.lowercased()) }
            if result.files.first == photo, let photo {
                thumbnailPath = try? await thumbnailGenerator.thumbnailPath(forArtwork: photo, named: photo)
            } else if let artworkURL = result.artworkURL {
                thumbnailPath = try? await thumbnailGenerator.thumbnailPath(forArtwork: artworkURL, named: result.fileURL)
                try? FileManager.default.removeItem(at: artworkURL)
            } else {
                thumbnailPath = try? await thumbnailGenerator.thumbnailPath(for: result.fileURL)
            }
            // A GIF lands in the downloads folder as the .gif alone. A single GIF keeps its MP4 in the
            // app's own storage for trimming; a post's converted MP4s are removed.
            var mediaURL = result.fileURL
            let gifURL = result.isAnimatedGIF ? await convertToGIF(result.fileURL) : nil
            if gifURL != nil, let folder = try? GIFSources.folder(), let stashed = GIFSources.stash(result.fileURL, in: folder) {
                mediaURL = stashed
            }
            var files = result.files
            if !result.animatedGIFs.isEmpty {
                var gifs: [URL: URL] = [:]
                for video in files where result.animatedGIFs.contains(video) {
                    gifs[video] = await convertToGIF(video)
                }
                files = GIFSources.replacing(files, with: gifs)
            }
            let item = DownloadItem(
                sourceURL: sourceURL,
                title: result.title,
                filePath: files.first?.path ?? mediaURL.path,
                thumbnailPath: thumbnailPath?.path,
                createdAt: Date(),
                gifPath: gifURL?.path,
                filePaths: files.isEmpty ? nil : files.map(\.path)
            )

            history.insert(item, at: 0)
            historyStore.save(history)
            ClipboardService.copyFiles(item.shareFileURLs)
            if item.isTrimmable {
                activeTrimSession = ActiveTrimSession(item: item)
            }
            inputText = ""
            if let summary = item.contentSummary {
                statusMessage = "Downloaded \(summary.lowercased()) and copied."
            } else if gifURL != nil {
                statusMessage = "Downloaded GIF and copied."
            } else if item.isAudio {
                statusMessage = "Downloaded audio and copied."
            } else if result.isAnimatedGIF {
                statusMessage = "Downloaded and copied as MP4 (GIF conversion failed)."
            } else {
                statusMessage = "Downloaded and copied."
            }
        } catch {
            let message = error.localizedDescription
            statusMessage = YtDlpUpdater.looksLikeOutdatedExtractor(message)
                ? message + "\nThis often means yt-dlp is out of date. Right-click the menu bar icon and choose Update yt-dlp."
                : message
        }

        isDownloading = false
        downloadProgress = nil

        // Links copied while a pasted download was running wait their turn.
        if !copiedLinkQueue.isEmpty, !isDrainingCopiedLinks {
            Task { await drainCopiedLinks() }
        }
    }

    /// Best-effort: if conversion fails, the MP4 is still there and gets used instead.
    private func convertToGIF(_ videoURL: URL) async -> URL? {
        statusMessage = "Converting to GIF..."
        let outputURL = await trimExporter.gifSaveURL(for: videoURL, selection: nil)
        return try? await trimExporter.exportGIF(sourceURL: videoURL, selection: nil, to: outputURL)
    }

    private func presentUpdateResult(
        _ result: UpdateCheckResult,
        downloadedUpdate: DownloadedUpdate?,
        currentVersion: String,
        manual: Bool
    ) {
        switch result {
        case .upToDate:
            guard manual else { return }
            let alert = NSAlert()
            alert.messageText = "MediaDownloader is up to date"
            alert.informativeText = "You are running version \(currentVersion)."
            alert.icon = NSImage(named: NSImage.applicationIconName)
            alert.addButton(withTitle: "OK")
            alert.runModal()
        case .updateAvailable(let update):
            let alert = NSAlert()
            alert.messageText = "MediaDownloader \(update.version) is ready"
            alert.informativeText = downloadedUpdate == nil
                ? "A new version is available. You are running \(currentVersion)."
                : "The update has been downloaded in the background. You are running \(currentVersion)."
            alert.icon = NSImage(named: NSImage.applicationIconName)
            alert.addButton(withTitle: "Update")
            alert.addButton(withTitle: "Later")

            if alert.runModal() == .alertFirstButtonReturn {
                if let downloadedUpdate {
                    NSWorkspace.shared.open(downloadedUpdate.fileURL)
                } else {
                    NSWorkspace.shared.open(update.downloadURL ?? update.releaseURL)
                }
            }
        }
    }

    private func presentUpdateError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Could not check for updates"
        alert.informativeText = error.localizedDescription
        alert.icon = NSImage(named: NSImage.applicationIconName)
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
