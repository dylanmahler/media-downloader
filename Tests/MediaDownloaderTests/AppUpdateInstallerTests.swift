@testable import MediaDownloader
import XCTest

final class AppUpdateInstallerTests: XCTestCase {
    /// Unsigned or ad-hoc builds (like `swift test`'s) have no team, so they never try to replace themselves.
    func testUnsignedBuildsDoNotInstallInPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = folder.appendingPathComponent("Fake.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let installer = AppUpdateInstaller(currentApp: app)
        XCTAssertNil(AppUpdateInstaller.teamIdentifier(of: app))
        XCTAssertFalse(installer.canInstallInPlace)
        XCTAssertThrowsError(try installer.prepare(archive: folder.appendingPathComponent("u.zip")))
    }

    /// The swap moves the old copy aside, moves the new one in, and drops the old one.
    func testSwapScriptReplacesTheApp() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let installed = folder.appendingPathComponent("Installed", isDirectory: true)
        let new = folder.appendingPathComponent("New", isDirectory: true)
        let backup = folder.appendingPathComponent("Backup", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: installed.appendingPathComponent("v"))
        try Data("new".utf8).write(to: new.appendingPathComponent("v"))
        defer { try? FileManager.default.removeItem(at: folder) }

        // Everything up to the relaunch; `open` itself isn't run in tests.
        let script = AppUpdateInstaller.swapScript.components(separatedBy: "/usr/bin/xattr")[0]
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "swap", "999999", new.path, installed.path, backup.path, ""]
        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("v"), encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
    }
}
