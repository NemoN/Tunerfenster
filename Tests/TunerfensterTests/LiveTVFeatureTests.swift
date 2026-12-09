import XCTest
import UserNotifications
@testable import Tunerfenster

@MainActor
private final class ReminderCenter: ProgrammeNotificationScheduling {
    var allowed = true
    var schedulingError: UNError?
    var requests = [String: UNNotificationRequest]()
    func authorize() async throws -> Bool { allowed }
    func add(_ request: UNNotificationRequest) async throws {
        if let schedulingError { throw schedulingError }
        requests[request.identifier] = request
    }
    func remove(_ id: String) { requests.removeValue(forKey: id) }
}

final class LiveTVFeatureTests: XCTestCase {
    func testNativeSeekClampsToReportedPTSAndTuneTime() throws {
        XCTAssertNil(ServerBufferClock(start: nil, end: 0, uptime: 40))
        let clock = try XCTUnwrap(ServerBufferClock(start: 900_000, end: 2_700_000, uptime: 40))
        XCTAssertEqual(clock.range(since: 5), 20...40)
        XCTAssertEqual(clock.range(since: 31), 31...40)
        XCTAssertEqual(clock.ticks(at: 35), 2_250_000)
        XCTAssertEqual(clock.ticks(at: 0), 900_000)
        XCTAssertEqual(clock.ticks(at: 100), 2_700_000)
    }

    @MainActor func testStartOfDisplayedProgrammeAcrossBoundaryAndEviction() {
        let earlier = Programme(eventId: 1, channelUuid: "tv", start: 1010, stop: 1030)
        let later = Programme(eventId: 2, channelUuid: "tv", start: 1030, stop: 1090)
        let schedule = ProgrammeSchedule(events: [earlier, later], channelID: "tv")
        func start(_ position: Double, _ range: ClosedRange<Double>) -> Double? {
            TimeshiftTimeline.programmeStart(schedule: schedule, position: position, epoch: 1000, range: range)
        }
        XCTAssertEqual(start(29, 10...50), 10)
        XCTAssertEqual(start(30, 10...50), 30)
        XCTAssertNil(start(29, 11...50))
        XCTAssertNil(start(95, 10...100))
    }

    func testContainerDetectionAcrossChunks() throws {
        var packets = Data(repeating: 0, count: 564)
        for offset in [2, 190, 378] { packets[offset] = 0x47 }
        let ts = try XCTUnwrap(TimeshiftBuffer()), other = try XCTUnwrap(TimeshiftBuffer())
        ts.append(packets.prefix(128))
        XCTAssertNil(ts.isTransportStream)
        ts.append(packets.dropFirst(128))
        XCTAssertEqual(ts.isTransportStream, true)
        other.append(Data(repeating: 2, count: 564))
        XCTAssertEqual(other.isTransportStream, false)
    }

    func testWatchedChannelsExtendTheSavedLastChannelPairToSixPerAccount() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SelectionStore(defaults: defaults)
        defaults.set(["server/user": ["B", "A"]], forKey: "watchedChannelsV1")
        XCTAssertEqual(store.recordWatched("B", scope: "server/user"), ["B", "A"])
        XCTAssertEqual(store.recordWatched("A", scope: "server/user"), ["A", "B"])
        for id in ["C", "D", "E", "F", "G"] { _ = store.recordWatched(id, scope: "server/user") }
        XCTAssertEqual(store.recordWatched("C", scope: "server/user"), ["C", "G", "F", "E", "D", "A"])
        XCTAssertEqual(SelectionStore(defaults: defaults).watchedChannels(scope: "server/user"), ["C", "G", "F", "E", "D", "A"])
        XCTAssertTrue(store.watchedChannels(scope: "server/other").isEmpty)
    }

    func testRecentChannelSectionsRespectVisibleRowsAndAvoidDuplicates() {
        let rows = ["a", "b", "c", "d"].map { TVChannelRow(channel: Channel(uuid: $0, name: $0)) }
        let grouped = TVChannelRow.partition(rows, history: ["d", "hidden", "a"])
        XCTAssertEqual(grouped.recent.map(\.id), ["d", "a"])
        XCTAssertEqual(grouped.others.map(\.id), ["b", "c"])
        XCTAssertEqual(TVChannelRow.partition(rows, history: []).others.map(\.id), ["a", "b", "c", "d"])
    }

    @MainActor func testReminderAuthorizationReschedulingAndRemovalSurviveRestart() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = ReminderCenter(), store = ProgrammeReminders(defaults: defaults, notifications: center)
        let now = Date()
        func event(_ offset: Double) -> Programme {
            Programme(eventId: 17, channelUuid: "abc", start: now.timeIntervalSince1970 + offset,
                      stop: now.timeIntervalSince1970 + offset + 1800, title: "Test", channelName: "TV")
        }
        let first = ProgrammeReminder(serverID: "home", event: event(600), channel: "TV")
        XCTAssertEqual(first.delay(from: now), 300, accuracy: 0.01)
        XCTAssertEqual(first.delay(from: now.addingTimeInterval(400)), 1)
        center.allowed = false
        do { try await store.toggle(first); XCTFail("Permission is required") } catch {}
        XCTAssertTrue(store.saved.isEmpty)
        center.allowed = true
        center.schedulingError = UNError(.notificationsNotAllowed)
        do {
            try await store.toggle(first)
            XCTFail("macOS rejected scheduling the notification")
        } catch AppError.message("reminderDenied", _) {
            XCTAssertTrue(store.saved.isEmpty)
            XCTAssertFalse(store.busy.contains(first.id))
        }
        center.schedulingError = nil
        try await store.toggle(first)
        let request = try XCTUnwrap(center.requests[first.id])
        let target = try XCTUnwrap(request.content.userInfo["programme"] as? Data)
        XCTAssertEqual(try JSONDecoder().decode(ProgrammeReminder.self, from: target), first)
        XCTAssertFalse(request.content.categoryIdentifier.isEmpty)
        let reopened = ProgrammeReminders(defaults: defaults, notifications: center)
        XCTAssertEqual(reopened.saved[first.id], first)
        await reopened.update(event: event(900), serverID: "other")
        XCTAssertEqual(reopened.saved[first.id], first)
        await reopened.update(event: event(900), serverID: "home")
        let updated = try XCTUnwrap(reopened.saved[first.id])
        XCTAssertEqual(updated.start, event(900).startDate)
        XCTAssertEqual(center.requests.count, 1)
        try await reopened.toggle(updated)
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertTrue(ProgrammeReminders(defaults: defaults, notifications: center).saved.isEmpty)
    }

    func testBriefRebufferAfterLongPlaybackDoesNotRestartStream() {
        var watch = PlaybackBufferingWatch()
        XCTAssertFalse(watch.observe(state: 3, now: 0))
        XCTAssertFalse(watch.observe(state: 2, now: 90))
        XCTAssertFalse(watch.observe(state: 3, now: 91))
        XCTAssertFalse(watch.observe(state: 1, now: 180))
        XCTAssertFalse(watch.observe(state: 2, now: 199))
        XCTAssertTrue(watch.observe(state: 2, now: 200))
        XCTAssertFalse(watch.observe(state: 3, now: 201))
        XCTAssertFalse(watch.observe(state: 2, now: 220))
    }

    func testTransportCapabilitiesTicketProfileAndLegacyServer() throws {
        let profiles = StreamingProfile.merge(http: [.init(key: "p", val: "pass"), .init(key: "b", val: "both")],
                                             htsp: [.init(key: "h", val: "htsp"), .init(key: "b", val: "both")])
        XCTAssertEqual(profiles.map(\.id), ["b", "h", "p"])
        XCTAssertEqual(profiles.map(\.http), [true, false, true])
        XCTAssertEqual(profiles.map(\.htsp), [true, true, false])
        let legacy = Data(#"{"id":"s","name":"Server","address":"http://localhost","username":"","auth":"none"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(ServerProfile.self, from: legacy).streamingProfile)
        let connection = Connection(address: "http://localhost", username: "", password: "", streamingProfile: "chosen")
        let profile = ServerProfile(connection: connection)
        XCTAssertEqual(try JSONDecoder().decode(ServerProfile.self, from: JSONEncoder().encode(profile)).streamingProfile, "chosen")
        let api = API(connection: connection)
        defer { api.close() }
        let expected = try api.streamURL(for: .init(id: 1, title: "TV", path: "stream/channel/a", sourceState: ""))
        let recordingURL = try api.streamURL(for: .init(id: -1, title: "DVR", path: "dvrfile/a", sourceState: ""))
        let recordingQuery = URLComponents(url: recordingURL, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(recordingQuery?.first { $0.name == "profile" }?.value, "pass")
        let url = try API.authorizedStreamURL(playlist: "/stream/channel/a?ticket=test&weight=99&profile=ignored", expected: expected)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.filter { $0.name == "profile" }.map(\.value), ["chosen"])
        XCTAssertEqual(items.filter { $0.name == "weight" }.map(\.value), ["1"])
        XCTAssertEqual(items.filter { $0.name == "ticket" }.map(\.value), ["test"])
    }
}
