import UserNotifications
import XCTest
@testable import Tunerfenster

@MainActor
private final class NoticeCenter: ProgrammeNotificationScheduling {
    var allowed = true
    var authorizationError: UNError?
    var failNextDelivery = false
    var delivered = [UNNotificationRequest]()
    func authorize() async throws -> Bool {
        if let authorizationError { throw authorizationError }
        return allowed
    }
    func add(_ request: UNNotificationRequest) async throws {
        if failNextDelivery { failNextDelivery = false; throw URLError(.timedOut) }
        delivered.append(request)
    }
    func remove(_ id: String) {}
}

final class RecordingNotificationTests: XCTestCase {
    private let id = String(repeating: "1", count: 32)
    private func item(_ state: String) -> SavedRecording {
        SavedRecording(uuid: id, disp_title: "Night train", channelname: "Channel 2", stop: 500, sched_status: state)
    }
    private func preferences() throws -> UserDefaults {
        let suite = "RecordingNotifications." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testBaselineRepeatsAndErrorsDuringRecording() {
        var history = RecordingNoticeHistory()
        let date = Date(timeIntervalSince1970: 475)
        func events(_ status: String) -> [RecordingNotice] {
            history.update([item(status), item(status)], at: date).map(\.1)
        }
        XCTAssertEqual(events("scheduled"), [])
        XCTAssertEqual(events("recording"), [.started])
        XCTAssertEqual(events("recording"), [])
        XCTAssertEqual(events("recordingError"), [.error])
        XCTAssertEqual(events("recording"), [])
        XCTAssertEqual(events("completedError"), [])
        XCTAssertEqual(events("completed"), [])

        for finalState in ["completedError", "completedWarning", "completedRerecord"] {
            XCTAssertEqual(events("scheduled"), [])
            XCTAssertEqual(events(finalState), [.error])
        }
        XCTAssertEqual(events("scheduled"), [])
        XCTAssertEqual(events("recordingError"), [.started, .error])
        XCTAssertEqual(events("completed"), [.completed])
    }

    func testNewShortRecordingAndExistingArchive() {
        var history = RecordingNoticeHistory()
        let date = Date(timeIntervalSince1970: 475)
        XCTAssertTrue(history.update([item("completed")], at: date).isEmpty)
        XCTAssertTrue(history.update([], at: date).isEmpty)
        XCTAssertEqual(history.update([item("completed")], at: date.addingTimeInterval(30)).map(\.1), [.completed])
        XCTAssertTrue(history.update([], at: date.addingTimeInterval(40)).isEmpty)
        XCTAssertTrue(history.update([item("completedError")], at: date.addingTimeInterval(50)).isEmpty)
    }

    @MainActor func testPreferencesAreIndependentAndFailedDeliveryIsRetriedOnce() async throws {
        let defaults = try preferences(), center = NoticeCenter()
        let service = RecordingNotifications(defaults: defaults, center: center)
        XCTAssertTrue(service.enabled.isEmpty)
        center.allowed = false
        do { try await service.setEnabled(.started, to: true); XCTFail("Permission denied") }
        catch AppError.message("recordingNoticeDenied", _) {}
        XCTAssertTrue(service.enabled.isEmpty)
        center.allowed = true
        center.authorizationError = UNError(.notificationsNotAllowed)
        do { try await service.setEnabled(.error, to: true); XCTFail("System rejected authorization") }
        catch AppError.message("recordingNoticeDenied", _) {}
        XCTAssertTrue(service.enabled.isEmpty)
        center.authorizationError = nil
        for kind in RecordingNotice.allCases { try await service.setEnabled(kind, to: true) }
        try await service.setEnabled(.started, to: false)
        XCTAssertEqual(RecordingNotifications(defaults: defaults, center: center).enabled, [.completed, .error, .conflict])

        let source = RecordingServerSource(id: "one", name: "Home", api: nil, localScope: "account")
        let other = RecordingServerSource(id: "two", name: "Office", api: nil, localScope: "account")
        let time = Date(timeIntervalSince1970: 490)
        for node in [source, other] { await service.receive([item("scheduled")], from: node, at: time) }
        await service.receive([item("recording")], from: source, at: time)
        center.failNextDelivery = true
        await service.receive([item("completed")], from: source, at: time)
        XCTAssertTrue(center.delivered.isEmpty)
        await service.receive([item("completed")], from: source, at: time)
        await service.receive([item("completed")], from: source, at: time)
        await service.receive([item("completedError")], from: other, at: time)
        XCTAssertEqual(center.delivered.map { $0.content.title }, [RecordingNotice.completed.title, RecordingNotice.error.title])
        XCTAssertEqual(center.delivered.last?.content.subtitle, "Night train")
        center.failNextDelivery = true
        await service.receive([item("scheduled")], from: source, at: time)
        await service.receive([item("completedError")], from: source, at: time)
        try await service.setEnabled(.error, to: false)
        await service.receive([item("completedError")], from: source, at: time)
        XCTAssertEqual(center.delivered.count, 2)
        let changedAccount = RecordingServerSource(id: "one", name: "Home", api: nil, localScope: "new account")
        await service.receive([item("completed")], from: changedAccount, at: time)
        XCTAssertEqual(center.delivered.count, 2)
    }

    @MainActor func testClickSelectsFailedRecordingOnTheOriginatingServerWithoutPlayback() async throws {
        let defaults = try preferences()
        let first = Monitor(selectionStore: .init(defaults: defaults), preferences: defaults)
        let second = Monitor(selectionStore: .init(defaults: defaults), preferences: defaults) { connection in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [NoticeRecordingProtocol.self]
            return API(connection: connection, configuration: configuration)
        }
        let connection = Connection(address: "http://notice.test", username: "test", password: "")
        let nodes = [ServerFleet.Node(profile: .init(id: "first", connection: first.connection), monitor: first),
                     ServerFleet.Node(profile: .init(id: "second", connection: connection), monitor: second)]
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "first", persistSelection: { _ in })
        defer { fleet.shutdown() }
        second.start(initialConnection: connection)
        for _ in 0..<150 where !second.connected { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(second.connected)

        let center = NoticeCenter(), service = RecordingNotifications(defaults: defaults, center: center)
        try await service.setEnabled(.error, to: true)
        try await service.setEnabled(.started, to: true)
        NoticeRecordingProtocol.setState("scheduled")
        await service.refresh(fleet)
        XCTAssertTrue(center.delivered.isEmpty)
        NoticeRecordingProtocol.setState("recording")
        await service.refresh(fleet)
        NoticeRecordingProtocol.setState("completedError")
        await service.refresh(fleet)
        await service.refresh(fleet)
        XCTAssertEqual(center.delivered.map { $0.content.title }, [RecordingNotice.started.title, RecordingNotice.error.title])
        let content = try XCTUnwrap(center.delivered.last?.content)
        XCTAssertEqual(content.categoryIdentifier, RecordingNotifications.category)
        var broughtForward = false
        service.showMainWindow = { broughtForward = true }
        service.open(try XCTUnwrap(content.userInfo["recording"] as? Data))
        XCTAssertTrue(broughtForward)
        let target = try XCTUnwrap(service.openRequest?.target)
        XCTAssertFalse(target.matches(fleet.recordingSources[0]))
        let opened = try await target.reveal(in: fleet)
        XCTAssertTrue(opened)
        XCTAssertEqual(fleet.activeID, "second")
        XCTAssertEqual(second.viewingMode, .recordings)
        XCTAssertEqual(second.recordings.selected?.id, id)
        XCTAssertEqual(second.recordings.selected?.status, "No signal")
        XCTAssertEqual(second.recordings.restoredSelectionID, id)
        XCTAssertFalse(second.recordings.playbackRequested)
        let missing = RecordingNoticeTarget(serverID: target.serverID, account: target.account, recordingID: String(repeating: "9", count: 32))
        do { _ = try await missing.reveal(in: fleet); XCTFail("Deleted recording") }
        catch AppError.message("recordingNoticeMissing", _) {}
        XCTAssertEqual(second.recordings.selected?.id, id)
    }
}

private final class NoticeRecordingProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var state = "scheduled"
    static func setState(_ value: String) { lock.withLock { state = value } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let id = String(repeating: "1", count: 32)
        let match = url.path.hasSuffix("/idnode/load") && URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "uuid" })?.value == id
        let state = Self.lock.withLock { Self.state }
        let entry = #"{"uuid":"\#(id)","disp_title":"Night train","sched_status":"\#(state)","status":"No signal","filesize":0}"#
        let entries = match || url.path.hasSuffix("/dvr/entry/grid") ? [entry] : []
        let data = Data(#"{"entries":[\#(entries.joined())],"total":\#(entries.count)}"#.utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
