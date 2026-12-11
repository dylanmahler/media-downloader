import Foundation
import Security

enum AppUpdateInstallError: LocalizedError {
    case unzipFailed
    case noAppInArchive
    case untrustedSignature
    case cannotReplaceApp

    var errorDescription: String? {
        switch self {
        case .unzipFailed:
            return "The downloaded update couldn't be unpacked."
        case .noAppInArchive:
            return "The downloaded update doesn't contain the app."
        case .untrustedSignature:
            return "The downloaded update isn't signed by the same developer as this app, so it wasn't installed."
        case .cannotReplaceApp:
            return "This copy of the app can't replace itself. Move it to Applications and try again."
        }
    }
}

/// Installs a downloaded release over the running app: unzip, check it's signed by the same Developer ID
/// team as this copy, then a small script waits for the app to quit, swaps the bundle and relaunches it.
struct AppUpdateInstaller {
    /// Passed to the relaunched app so it starts quietly instead of opening its window (and it's opened
    /// in the background, so activating it doesn't open the window either).
    static let relaunchArgument = "--after-update"

    let currentApp: URL

    init(currentApp: URL = Bundle.main.bundleURL) {
        self.currentApp = currentApp
    }

    /// Only a Developer ID–signed copy in a folder it can write to updates itself. Development builds
    /// (ad-hoc signed, no team) keep the old "open the download" flow.
    var canInstallInPlace: Bool {
        currentApp.pathExtension == "app"
            && Self.teamIdentifier(of: currentApp) != nil
            && FileManager.default.isWritableFile(atPath: currentApp.deletingLastPathComponent().path)
    }

    /// Unpacks the release archive next to it and returns the verified app inside.
    func prepare(archive: URL) throws -> URL {
        guard canInstallInPlace, let team = Self.teamIdentifier(of: currentApp) else {
            throw AppUpdateInstallError.cannotReplaceApp
        }

        let staging = archive.deletingLastPathComponent().appendingPathComponent("Staged", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, staging.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw AppUpdateInstallError.unzipFailed }

        let contents = try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
        guard let newApp = contents.first(where: { $0.pathExtension == "app" }) else {
            throw AppUpdateInstallError.noAppInArchive
        }
        guard Self.isSigned(newApp, byTeam: team),
              Bundle(url: newApp)?.bundleIdentifier == Bundle(url: currentApp)?.bundleIdentifier
        else {
            throw AppUpdateInstallError.untrustedSignature
        }
        return newApp
    }

    /// Starts the swap script. The caller quits the app straight after; the script waits for that.
    func installAndRelaunch(_ newApp: URL, quietly: Bool) throws {
        let backup = newApp.deletingLastPathComponent()
            .appendingPathComponent("Previous-\(UUID().uuidString).app", isDirectory: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", Self.swapScript, "swap",
            String(ProcessInfo.processInfo.processIdentifier),
            newApp.path,
            currentApp.path,
            backup.path,
            quietly ? Self.relaunchArgument : "",
        ]
        try process.run()
    }

    /// $1 pid to wait for, $2 new app, $3 installed app, $4 backup path, $5 launch argument (may be empty).
    /// Moves the old copy aside first and puts it back if the new one can't be moved in.
    static let swapScript = """
    while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
    mv "$3" "$4" || exit 1
    if mv "$2" "$3"; then
      rm -rf "$4"
    else
      mv "$4" "$3"
    fi
    /usr/bin/xattr -dr com.apple.quarantine "$3" 2>/dev/null
    if [ -n "$5" ]; then
      /usr/bin/open -g "$3" --args "$5"
    else
      /usr/bin/open "$3"
    fi
    """

    static func teamIdentifier(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any]
        else { return nil }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        return team?.isEmpty == false ? team : nil
    }

    /// A valid Apple-anchored signature whose leaf certificate belongs to `team`, checked over the whole bundle.
    static func isSigned(_ app: URL, byTeam team: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}
