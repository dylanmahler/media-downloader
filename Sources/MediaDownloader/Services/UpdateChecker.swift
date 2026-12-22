import Foundation

struct AppUpdate: Equatable {
    let version: String
    let releaseURL: URL
    let downloadURL: URL?
    /// The release's .zip, which the app can unpack and install over itself.
    var archiveURL: URL? = nil
}

struct DownloadedUpdate: Equatable {
    let update: AppUpdate
    let fileURL: URL
}

enum UpdateCheckResult: Equatable {
    case upToDate
    case updateAvailable(AppUpdate)
}

enum UpdateCheckError: LocalizedError {
    case invalidResponse
    case missingDownloadAsset
    case unversionedBuild

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Could not read the latest GitHub release."
        case .missingDownloadAsset:
            return "The latest GitHub release does not include a downloadable macOS app."
        case .unversionedBuild:
            return "This is a development build, so it doesn't update itself. The release in Applications does."
        }
    }
}

struct UpdateChecker {
    private let latestReleaseURL: URL
    private let session: URLSession

    /// This fork's own releases. Upstream releases lack the fork's features, so they must never be offered as updates.
    static let defaultRepository = "dylanmahler/media-downloader"
    /// Only the release build (this id, signed by release_macos.sh) checks for updates; dev builds use com.local.
    static let releaseBundleIdentifier = "com.pixelpoint.MediaDownloader"

    init(
        repository: String = UpdateChecker.defaultRepository,
        session: URLSession = .shared
    ) {
        latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        self.session = session
    }

    func check(currentVersion: String) async throws -> UpdateCheckResult {
        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MediaDownloader", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }
        // GitHub answers 404 when the repository has no releases yet: nothing newer exists.
        if httpResponse.statusCode == 404 {
            return .upToDate
        }
        guard 200..<300 ~= httpResponse.statusCode else {
            throw UpdateCheckError.invalidResponse
        }

        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let latestVersion = release.tagName.normalizedVersionTag
        guard Version(latestVersion) > Version(currentVersion.normalizedVersionTag) else {
            return .upToDate
        }

        return .updateAvailable(AppUpdate(
            version: latestVersion,
            releaseURL: release.htmlURL,
            downloadURL: release.preferredDownloadURL,
            archiveURL: release.archiveURL
        ))
    }

    func download(_ update: AppUpdate) async throws -> DownloadedUpdate {
        guard let downloadURL = update.archiveURL ?? update.downloadURL else {
            throw UpdateCheckError.missingDownloadAsset
        }

        var request = URLRequest(url: downloadURL)
        request.setValue("MediaDownloader", forHTTPHeaderField: "User-Agent")

        let (temporaryURL, response) = try await session.download(for: request)
        let fileName = Self.downloadFileName(from: response, fallbackURL: downloadURL)
        let directory = try Self.updateDownloadDirectory(for: update.version)
        let destinationURL = directory.appendingPathComponent(fileName, isDirectory: false)

        try? FileManager.default.removeItem(at: destinationURL)
        try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)

        return DownloadedUpdate(update: update, fileURL: destinationURL)
    }

    static func downloadFileName(from response: URLResponse?, fallbackURL: URL) -> String {
        if let suggestedFileName = response?.suggestedFilename, !suggestedFileName.isEmpty {
            return suggestedFileName
        }

        let fallbackName = fallbackURL.lastPathComponent
        let lowercaseName = fallbackName.lowercased()
        guard !fallbackName.isEmpty, lowercaseName.hasSuffix(".zip") || lowercaseName.hasSuffix(".dmg") else {
            return "MediaDownloader-update.zip"
        }

        return fallbackName
    }

    private static func updateDownloadDirectory(for version: String) throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let directory = caches
            .appendingPathComponent("MediaDownloader", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
            .appendingPathComponent(version, isDirectory: true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

struct Version: Comparable, Equatable {
    private let parts: [Int]

    init(_ rawValue: String) {
        parts = rawValue
            .normalizedVersionTag
            .split(separator: ".")
            .map { component in
                let numericPrefix = component.prefix { $0.isNumber }
                return Int(numericPrefix) ?? 0
            }
    }

    static func < (lhs: Version, rhs: Version) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)

        for index in 0..<count {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0

            if left != right {
                return left < right
            }
        }

        return false
    }
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let htmlURL: URL
    let assets: [Asset]

    var archiveURL: URL? {
        assets.first { $0.name.lowercased().hasSuffix(".zip") }?.browserDownloadURL
    }

    var preferredDownloadURL: URL? {
        assets.first { asset in
            asset.name.lowercased().hasSuffix(".dmg")
        }?.browserDownloadURL ?? assets.first { asset in
            let name = asset.name.lowercased()
            return name.hasSuffix(".zip") || name.hasSuffix(".dmg")
        }?.browserDownloadURL
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case assets
    }
}

private extension String {
    var normalizedVersionTag: String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("v") {
            return String(trimmed.dropFirst())
        }

        return trimmed
    }
}
