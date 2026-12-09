import XCTest
@testable import Tunerfenster

final class ChannelDiscoveryTests: XCTestCase {
    func testFrequencyCountsOneVisitAfterFifteenMinutesOfPlayback() {
        var session = ChannelWatchSession()
        for minute in 0..<15 {
            XCTAssertFalse(session.sample(channel: "one", playing: true, uptime: Double(minute * 60)))
        }
        XCTAssertFalse(session.sample(channel: "one", playing: false, uptime: 850))
        XCTAssertFalse(session.sample(channel: "one", playing: true, uptime: 900))
        XCTAssertTrue(session.sample(channel: "one", playing: true, uptime: 960))
        XCTAssertFalse(session.sample(channel: "one", playing: true, uptime: 1020))
        XCTAssertFalse(session.sample(channel: "two", playing: true, uptime: 1080))
        XCTAssertFalse(session.sample(channel: "two", playing: true, uptime: 2080))
    }

    func testRanksQualifiedVisitsByCountThenRecencyAndKeepsAccountsSeparate() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SelectionStore(defaults: defaults)
        let visits = ["A", "A", "B", "C"].enumerated().map {
            ChannelWatchVisit(channel: $0.element, date: Date(timeIntervalSince1970: Double($0.offset)))
        }
        store.saveChannelVisits(visits, scope: "server/user")
        XCTAssertEqual(ChannelWatchVisit.ranking(store.channelVisits(scope: "server/user")), ["A", "C", "B"])
        XCTAssertTrue(store.channelVisits(scope: "server/other").isEmpty)
    }

    func testPictureQualityRequiresReportedDimensionsAndAgreement() throws {
        func quality(_ tracks: String) throws -> ChannelPictureQuality? {
            try JSONDecoder().decode(ChannelPictureQuality.Streams.self, from: Data(("{\"streams\":" + tracks + "}").utf8)).quality
        }
        for (height, expected) in [(576, "SD"), (720, "HD"), (1080, "FHD"), (2160, "UHD")] {
            XCTAssertEqual(try quality("[{\"type\":\"AAC\"},{\"width\":1920,\"height\":\(height)}]")?.rawValue, expected)
        }
        XCTAssertNil(try quality("[{\"width\":0,\"height\":1080}]"))
        XCTAssertNil(try quality("[{\"width\":1280,\"height\":720},{\"width\":1920,\"height\":1080}]"))
    }

    @MainActor func testBonjourAddressUsesTheAdvertisedHTTPPortAndWebRoot() {
        XCTAssertEqual(ServerDiscovery.address(host: "server.local.", port: 8088, path: "/tv h"),
                       "http://server.local:8088/tv%20h")
        XCTAssertNil(ServerDiscovery.address(host: "server.local.", port: -1, path: "/"))
    }

    @MainActor func testConnectionTestAndQualityUseTheSelectedBasePathAndShareServiceRequests() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://fixture.invalid/tvh", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let calls = expectation(description: "One lookup for two consumers of the same service")
        calls.assertForOverFulfill = true
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            switch url.path {
            case "/tvh/api/channel/grid":
                XCTAssertEqual(query?.first, URLQueryItem(name: "limit", value: "1"))
                return Data(#"{"entries":[]}"#.utf8)
            case "/tvh/api/service/streams":
                XCTAssertEqual(query?.first, URLQueryItem(name: "uuid", value: "test"))
                calls.fulfill()
                return Data(#"{"streams":[{"width":1920,"height":1080}]}"#.utf8)
            default: throw URLError(.unsupportedURL)
            }
        }
        try await api.testChannelAccess()
        async let first = api.pictureQuality(for: "test")
        async let second = api.pictureQuality(for: "test")
        let pair = await (first, second)
        XCTAssertEqual(pair.0, .fullHD)
        XCTAssertEqual(pair.1, .fullHD)
        await fulfillment(of: [calls], timeout: 1)
    }
}
