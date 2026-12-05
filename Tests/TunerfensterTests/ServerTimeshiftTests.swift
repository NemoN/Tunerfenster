import XCTest
@testable import Tunerfenster

final class ServerTimeshiftTests: XCTestCase {
    func testReadsCurrentServerValuesInMinutesAndMiB() async throws {
        let api = makeAPI()
        defer { api.close() }
        let status = try await api.serverTimeshiftStatus()
        guard case .configured(let configuration) = status else { return XCTFail("Expected server configuration") }
        XCTAssertTrue(configuration.enabled)
        XCTAssertEqual(configuration.onDemand, true)
        XCTAssertEqual(configuration.durationMinutes, 90)
        XCTAssertEqual(configuration.storageMiB, 4096)
        XCTAssertEqual(configuration.unlimitedDuration, false)
        XCTAssertEqual(configuration.unlimitedStorage, true)
        XCTAssertEqual(configuration.ramMiB, 256)
        XCTAssertEqual(configuration.ramOnly, false)
    }

    func testFallsBackToCapabilitiesWhenConfigRequiresAdmin() async throws {
        for (host, advertised) in [("restricted", true), ("disabled", false)] {
            let api = makeAPI(host: host)
            defer { api.close() }
            let status = try await api.serverTimeshiftStatus()
            XCTAssertEqual(status, .capability(advertised: advertised, requiresAdmin: true))
        }
    }

    func testInaccessibleServerLeavesCapabilityUnknown() async throws {
        let api = makeAPI(host: "unreachable")
        defer { api.close() }
        let status = try await api.serverTimeshiftStatus()
        XCTAssertEqual(status, .capability(advertised: nil, requiresAdmin: false))
    }

    private func makeAPI(host: String = "admin") -> API {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ServerTimeshiftURLProtocol.self]
        return API(connection: Connection(address: "http://\(host).example/webroot", username: "", password: ""),
                   configuration: configuration)
    }
}

private final class ServerTimeshiftURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, request.httpMethod == "GET" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let status: Int
        let body: String
        switch (url.host, url.path) {
        case ("admin.example", "/webroot/api/timeshift/config/load"):
            status = 200
            body = """
            {"entries":[{"params":[
              {"id":"enabled","value":true},{"id":"ondemand","value":1},
              {"id":"max_period","value":90},{"id":"unlimited_period","value":false},
              {"id":"max_size","value":4096},{"id":"unlimited_size","value":true},
              {"id":"ram_size","value":256},{"id":"ram_only","value":0}
            ]}]}
            """
        case ("restricted.example", "/webroot/api/config/capabilities"):
            status = 200
            body = #"["tvadapters","timeshift"]"#
        case ("disabled.example", "/webroot/api/config/capabilities"):
            status = 200
            body = #"["tvadapters"]"#
        case ("restricted.example", "/webroot/api/timeshift/config/load"),
             ("disabled.example", "/webroot/api/timeshift/config/load"):
            status = 403
            body = ""
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
