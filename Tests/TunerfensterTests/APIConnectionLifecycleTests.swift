import XCTest
@testable import Tunerfenster

final class APIConnectionLifecycleTests: XCTestCase {
    func testClosedAPIRejectsRecordingIndexRequestsAndLocalArtworkDownloads() async {
        let api = makeAPI()
        api.close()

        do {
            let _: [RecordingEntry] = try await api.all("dvr/entry/grid_upcoming")
            XCTFail("A closed API must reject the recording index request")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cancelled)
        }

        let image = await api.programmeImage(for: ["imagecache/1"])
        XCTAssertNil(image)
    }

    func testClosingAPICancelsAnInFlightRecordingIndexRequest() async {
        let api = makeAPI()
        let started = expectation(forNotification: StalledAPIURLProtocol.started, object: nil)
        let request = Task {
            let entries: [RecordingEntry] = try await api.all("dvr/entry/grid_upcoming")
            return entries
        }
        defer { api.close() }

        await fulfillment(of: [started], timeout: 3)
        api.close()

        switch await request.result {
        case .success: XCTFail("Closing the API must cancel the in-flight request")
        case .failure(let error): XCTAssertEqual((error as? URLError)?.code, .cancelled)
        }
    }

    private func makeAPI() -> API {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StalledAPIURLProtocol.self]
        return API(connection: Connection(address: "http://tvheadend.test", username: "", password: ""),
                   configuration: configuration)
    }
}

private final class StalledAPIURLProtocol: URLProtocol {
    static let started = Notification.Name("StalledAPIURLProtocol.started")

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        NotificationCenter.default.post(name: Self.started, object: nil)
    }
}
