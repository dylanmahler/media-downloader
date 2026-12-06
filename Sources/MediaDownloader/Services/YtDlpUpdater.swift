import Foundation

/// Keeps yt-dlp current: sites change often and an old yt-dlp is the usual reason downloads break.
actor YtDlpUpdater {
    enum Outcome: Equatable {
        case skipped
        case upToDate(version: String)
        case updated(from: String, to: String)
        case failed(String)

        var didUpdate: Bool {
            if case .updated = self { return true }
            return false
        }

        var message: String? {
            switch self {
            case .skipped:
                return nil
            case .upToDate(let version):
                return "yt-dlp is up to date (\(version))."
            case .updated(let from, let to):
                return "Updated yt-dlp from \(from) to \(to)."
            case .failed(let reason):
                return "Couldn't update yt-dlp. \(reason)"
            }
        }
    }

    nonisolated static let lastCheckKey = "ytDlpLastUpdateCheck"
    nonisolated static let checkInterval: TimeInterval = 24 * 60 * 60

    private let defaults: UserDefaults
    private var isRunning = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Quietly updates at most once a day unless `force` is set. Never throws: downloads must not wait on it.
    func update(force: Bool) async -> Outcome {
        let lastCheck = defaults.object(forKey: Self.lastCheckKey) as? Date
        guard force || Self.isDue(lastCheck: lastCheck, now: Date()), !isRunning else {
            return .skipped
        }
        guard let ytDlpPath = DependencyChecker.executablePath(named: "yt-dlp") else {
            return .failed("yt-dlp isn't installed.")
        }

        isRunning = true
        defer { isRunning = false }

        let before = (try? await Self.run(["yt-dlp", "--version"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
        do {
            _ = try await Self.run(Self.updateCommand(forExecutableAt: ytDlpPath))
        } catch {
            return .failed(Self.lastLine(of: error.localizedDescription))
        }
        defaults.set(Date(), forKey: Self.lastCheckKey)

        let after = (try? await Self.run(["yt-dlp", "--version"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? before
        return after == before ? .upToDate(version: after) : .updated(from: before, to: after)
    }

    nonisolated static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= checkInterval
    }

    /// Homebrew installs must be upgraded through brew; `yt-dlp -U` refuses to touch them.
    nonisolated static func updateCommand(forExecutableAt path: String) -> [String] {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if resolved.contains("/Cellar/") || resolved.contains("/homebrew/") {
            return ["brew", "upgrade", "yt-dlp"]
        }
        return ["yt-dlp", "-U"]
    }

    /// Download errors that usually mean yt-dlp is out of date for the site, not that the link is bad.
    nonisolated static func looksLikeOutdatedExtractor(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return [
            "unable to extract",
            "unable to download json metadata",
            "nsig extraction failed",
            "signature extraction failed",
            "please report this issue",
            "requested format is not available",
            "http error 403"
        ].contains { lowered.contains($0) }
    }

    private nonisolated static func lastLine(of text: String) -> String {
        text.split(whereSeparator: \.isNewline).last.map(String.init) ?? text
    }

    private static func run(_ arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()
            let output = UpdaterOutputBuffer()
            let errors = UpdaterOutputBuffer()

            var environment = DependencyChecker.processEnvironment
            environment["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
            environment["HOMEBREW_NO_ENV_HINTS"] = "1"
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            process.environment = environment
            process.standardOutput = stdout
            process.standardError = stderr
            process.qualityOfService = .utility

            stdout.fileHandleForReading.readabilityHandler = { output.append($0.availableData) }
            stderr.fileHandleForReading.readabilityHandler = { errors.append($0.availableData) }

            process.terminationHandler = { process in
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                output.append(stdout.fileHandleForReading.readDataToEndOfFile())
                errors.append(stderr.fileHandleForReading.readDataToEndOfFile())

                if process.terminationStatus == 0 {
                    continuation.resume(returning: output.finish())
                } else {
                    continuation.resume(throwing: MediaDownloaderError.processFailed(errors.finish()))
                }
            }

            do {
                try process.run()
            } catch {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

/// Thread-safe output buffer, read as data arrives so `brew` can't stall on a full pipe.
private final class UpdaterOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func finish() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
