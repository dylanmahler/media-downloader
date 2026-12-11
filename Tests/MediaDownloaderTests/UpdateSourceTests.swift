import XCTest
@testable import MediaDownloader

final class UpdateSourceTests: XCTestCase {
    override func tearDown() {
        StubProtocol.handler = nil
        super.tearDown()
    }

    func testChecksTheForkNotUpstream() async throws {
        var requested: URL?
        StubProtocol.handler = { request in
            requested = request.url
            return (404, Data())
        }
        _ = try await UpdateChecker(session: StubProtocol.session).check(currentVersion: "0.2.0")
        XCTAssertEqual(requested?.absoluteString, "https://api.github.com/repos/dylanmahler/media-downloader/releases/latest")
    }

    func testNoReleasesMeansUpToDate() async throws {
        StubProtocol.handler = { _ in (404, Data()) }
        let result = try await UpdateChecker(session: StubProtocol.session).check(currentVersion: "0.2.0")
        XCTAssertEqual(result, .upToDate)
    }

    func testPicksTheZipToInstallAndTheDMGToOpen() async throws {
        let json = """
        {"tag_name": "v9.0.0", "html_url": "https://github.com/dylanmahler/media-downloader/releases/tag/v9.0.0",
         "assets": [
           {"name": "MediaDownloader-macos-arm64.dmg", "browser_download_url": "https://example.com/a.dmg"},
           {"name": "MediaDownloader-macos-arm64.zip", "browser_download_url": "https://example.com/a.zip"}
         ]}
        """
        StubProtocol.handler = { _ in (200, Data(json.utf8)) }
        let result = try await UpdateChecker(session: StubProtocol.session).check(currentVersion: "0.3.4")
        guard case .updateAvailable(let update) = result else { return XCTFail("expected an update") }
        XCTAssertEqual(update.archiveURL?.absoluteString, "https://example.com/a.zip")
        XCTAssertEqual(update.downloadURL?.absoluteString, "https://example.com/a.dmg")
    }

    func testServerErrorsStillThrow() async {
        StubProtocol.handler = { _ in (500, Data()) }
        do {
            _ = try await UpdateChecker(session: StubProtocol.session).check(currentVersion: "0.2.0")
            XCTFail("expected an error")
        } catch {}
    }
}

private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
