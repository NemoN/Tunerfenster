import XCTest
@testable import Tunerfenster

private actor RecordingStub: RecordingAPI {
    let profiles: [RecordingProfile]
    let event: Programme?
    var requests = [(Int, String)]()
    var entry: RecordingEntry?
    var created = [String: RecordingEntry]()
    var stops = [String]()
    let keepRunning: Bool
    let refuseStop: Bool
    let refuseActiveCheck: Bool
    var delayProfiles = false
    var profileReads = 0
    func setDelayProfiles(_ value: Bool) { delayProfiles = value }
    init(profiles: [RecordingProfile], event: Programme?, entry: RecordingEntry? = nil,
         keepRunning: Bool = false, refuseStop: Bool = false, refuseActiveCheck: Bool = false) {
        self.profiles = profiles; self.event = event; self.entry = entry
        self.keepRunning = keepRunning; self.refuseStop = refuseStop
        self.refuseActiveCheck = refuseActiveCheck
    }
    func recordingProfiles() async throws -> [RecordingProfile] {
        profileReads += 1
        if delayProfiles { try await Task.sleep(for: .seconds(10)) }
        return profiles
    }
    func seedRecording(_ entry: RecordingEntry) { created[entry.uuid] = entry }
    func recordingEvent(_ event: Programme, language: AppLanguage) async throws -> Programme? {
        try await Task.sleep(for: .milliseconds(20))
        return self.event
    }
    func activeRecordings(for event: Programme) async throws -> [RecordingEntry] {
        if refuseActiveCheck { throw AppError.message("missingPermissions") }
        return (Array(created.values) + [entry].compactMap { $0 }).filter { !$0.isFinished && $0.refersTo(event) }
    }
    func recordProgramme(_ event: Programme, options: RecordingOptions, language: AppLanguage) async throws -> String {
        requests.append((event.id, options.profileID))
        let uuid = requests.count == 1 ? "recording-id" : "recording-id-\(requests.count)"
        created[uuid] = RecordingEntry(uuid: uuid, channel: event.channelUuid, broadcast: event.id, sched_status: "recording")
        return uuid
    }
    func recordingStatus(uuid: String) async throws -> RecordingEntry? {
        try await Task.sleep(for: .milliseconds(20))
        return created[uuid] ?? entry
    }
    func stopRecording(uuid: String) async throws {
        stops.append(uuid)
        if refuseStop { throw AppError.message("missingPermissions") }
        if let entry, entry.uuid == uuid, !keepRunning {
            self.entry = RecordingEntry(uuid: entry.uuid, channel: entry.channel, broadcast: entry.broadcast, sched_status: "completed")
        }
        if let entry = created[uuid], !keepRunning {
            created[uuid] = RecordingEntry(uuid: entry.uuid, channel: entry.channel, broadcast: entry.broadcast, sched_status: "completed")
        }
    }
}

final class RecordingTests: XCTestCase {
    func testRecordingSpaceKeepsAFullDiskDistinctFromAnUnavailableReading() throws {
        func space(_ json: String) throws -> Int64? {
            try JSONDecoder().decode(RecordingSpaceReport.self, from: Data(json.utf8)).freeBytes
        }
        XCTAssertEqual(try space(#"{"messages":[{"notificationClass":"setServerIpPort"},{"freediskspace":8500000000000,"totaldiskspace":10000000000000}]}"#), 8_500_000_000_000)
        XCTAssertEqual(try space(#"{"messages":[{"freediskspace":0,"totaldiskspace":1000}]}"#), 0)
        XCTAssertNil(try space(#"{"messages":[{"dvr":0}]}"#))
        XCTAssertNil(try space(#"{"messages":[{"freediskspace":123,"totaldiskspace":10}]}"#))
        XCTAssertNil(try space(#"{"messages":[{"freediskspace":-1}]}"#))
    }

    private let now = Date(timeIntervalSince1970: 150)

    @MainActor func testCancelledAvailabilityCheckPreservesProfilesAndAllowsImmediateRetry() async {
        var time = Date(timeIntervalSince1970: 150)
        let recorder = Recorder(now: { time })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: nil)
        recorder.configure(stub)
        await recorder.refreshAvailability()
        XCTAssertEqual(recorder.profile?.uuid, "default")
        time = time.addingTimeInterval(50)
        await stub.setDelayProfiles(true)
        let task = Task { await recorder.refreshAvailability(force: true) }
        for _ in 0..<100 where !recorder.checking { await Task.yield() }
        XCTAssertTrue(recorder.checking)
        task.cancel()
        await task.value
        XCTAssertFalse(recorder.checking)
        XCTAssertNil(recorder.availabilityError)
        XCTAssertEqual(recorder.profile?.uuid, "default")
        await stub.setDelayProfiles(false)
        await recorder.refreshAvailability()
        let reads = await stub.profileReads
        XCTAssertEqual(reads, 3)
        recorder.configure(nil)
    }

    @MainActor func testElapsedTimeUsesRecorderSubscriptionAndSurvivesAppRelaunch() async {
        var active = event
        active.dvrUuid = "existing"; active.dvrState = "recording"
        let entry = RecordingEntry(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "recording",
                                   create: 130, start_real: 90)
        let api = RecordingStub(profiles: [], event: active, entry: entry)
        let subscription = Subscription(id: 1, channel: "News", title: "DVR: Current", start: 135)
        for _ in 0..<2 {
            let recorder = Recorder(now: { self.now })
            recorder.configure(api)
            await recorder.refreshRecording(active)
            let start = recorder.startedAt(for: active, subscriptions: [subscription], channelName: "News")
            XCTAssertEqual(start, Date(timeIntervalSince1970: 135))
            XCTAssertEqual(RecordingElapsed.label(since: start, at: now), "00:00:15")
        }
    }

    @MainActor func testElapsedTimeIgnoresOtherProgrammesAndUsesLateCreationInsteadOfEPGStart() async {
        var active = event
        active.dvrUuid = "new"; active.dvrState = "recording"
        let entry = RecordingEntry(uuid: "new", channel: "channel", broadcast: 42, sched_status: "recording",
                                   create: 140, start_real: 90)
        let recorder = Recorder(now: { self.now })
        recorder.configure(RecordingStub(profiles: [], event: active, entry: entry))
        await recorder.refreshRecording(active)
        let unrelated = [
            Subscription(id: 1, channel: "Other channel", title: "DVR: Current", start: 145),
            Subscription(id: 2, channel: "News", title: "DVR: Other programme", start: 146),
            Subscription(id: 3, channel: "News", title: "HTTP", start: 147),
            Subscription(id: 4, channel: "News", title: "DVR: Current", start: 130)
        ]
        let start = recorder.startedAt(for: active, subscriptions: unrelated, channelName: "News")
        XCTAssertEqual(start, Date(timeIntervalSince1970: 140))
        XCTAssertEqual(RecordingElapsed.label(since: start, at: now), "00:00:10")
    }

    @MainActor func testMissingRecordingTimestampDoesNotInventProgrammeElapsedTime() {
        var active = event
        active.dvrUuid = "existing"; active.dvrState = "recording"
        let recorder = Recorder(now: { self.now })
        XCTAssertNil(recorder.startedAt(for: active, subscriptions: [], channelName: "News"))
    }

    func testElapsedClockPadsHoursAndClampsFutureStarts() {
        let start = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(RecordingElapsed.label(since: start, at: Date(timeIntervalSince1970: 100)), "00:00:00")
        XCTAssertEqual(RecordingElapsed.label(since: start, at: Date(timeIntervalSince1970: 100 + 3723)), "01:02:03")
        XCTAssertEqual(RecordingElapsed.label(since: start, at: Date(timeIntervalSince1970: 90)), "00:00:00")
        XCTAssertNil(RecordingElapsed.label(since: nil, at: now))
    }
    private var event: Programme { Programme(eventId: 42, channelUuid: "channel", start: 100, stop: 200, title: "Current") }
    private var active: Programme {
        var result = event
        result.dvrUuid = "existing"
        result.dvrState = "recording"
        return result
    }

    @MainActor func testGracefulStopTargetsOneUUIDAndPreventsDoubleClick() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [], event: active,
                                 entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "recording"))
        recorder.configure(stub)
        XCTAssertTrue(recorder.canStop(active), "Stopping must remain possible if a recording profile was disabled")
        async let first: Void = recorder.stop(active)
        await recorder.stop(active)
        await first
        let stops = await stub.stops
        XCTAssertEqual(stops, ["existing"])
        XCTAssertTrue(recorder.stopped.contains("existing"))
        XCTAssertFalse(recorder.isRecording(active))
        XCTAssertFalse(recorder.canRecord(active), "Starting again still requires an available recording profile")
        XCTAssertNil(recorder.errors[Recorder.key(active)])
    }

    @MainActor func testStoppedProgrammeCanRestartRepeatedlyAndStopTheNewUUIDWithStaleEPG() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: active,
                                 entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "recording"))
        recorder.configure(stub)
        await recorder.refreshAvailability()
        await recorder.stop(active)
        XCTAssertTrue(recorder.canRestart(active))
        XCTAssertTrue(recorder.canRecord(active))
        for uuid in ["recording-id", "recording-id-2"] {
            async let first: Void = recorder.record(active)
            await recorder.record(active)
            await first
            XCTAssertEqual(recorder.recording(for: active).dvrUuid, uuid)
            XCTAssertTrue(recorder.isRecording(active))
            XCTAssertFalse(recorder.canRecord(active))
            XCTAssertFalse(recorder.canRestart(active))
            await recorder.stop(active)
            XCTAssertFalse(recorder.isRecording(active))
            XCTAssertTrue(recorder.canRecord(active))
        }
        let stops = await stub.stops
        let requests = await stub.requests
        let previous = await stub.entry
        let created = await stub.created
        XCTAssertEqual(stops, ["existing", "recording-id", "recording-id-2"])
        XCTAssertEqual(requests.count, 2, "Double clicks must not create extra files")
        XCTAssertTrue(previous?.isFinished == true, "The original entry must remain intact")
        XCTAssertEqual(created.count, 2)
        XCTAssertTrue(created.values.allSatisfy(\.isFinished))
        XCTAssertNil(recorder.errors[Recorder.key(active)])
    }

    @MainActor func testFinishedRecordingCanRestartAfterAppRestartButOnlyDuringItsProgramme() async {
        var completed = active
        completed.dvrState = "completed"
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: completed,
                                 entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "completed"))
        recorder.configure(stub)
        await recorder.refreshAvailability()
        XCTAssertTrue(recorder.stopped.isEmpty, "No in-memory stop history is required")
        XCTAssertTrue(recorder.canRecord(completed))
        await recorder.record(completed)
        XCTAssertTrue(recorder.isRecording(completed))
        XCTAssertEqual(recorder.recording(for: completed).dvrUuid, "recording-id")

        let ended = Recorder(now: { Date(timeIntervalSince1970: 200) })
        ended.configure(stub)
        await ended.refreshAvailability()
        XCTAssertFalse(ended.canRestart(completed))
        XCTAssertFalse(ended.canRecord(completed))
    }

    @MainActor func testAnotherClientsActiveRecordingBlocksRestartDespiteStaleCompletedEPG() async {
        var completed = active
        completed.dvrState = "completed"
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: completed,
                                 entry: .init(uuid: "other-client", channel: "channel", broadcast: 42, sched_status: "recording"))
        recorder.configure(stub)
        await recorder.refreshAvailability()
        await recorder.record(completed)
        let requests = await stub.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(recorder.isRecording(completed))
        XCTAssertEqual(recorder.recording(for: completed).dvrUuid, "other-client")
        XCTAssertFalse(recorder.canRecord(completed))
        await recorder.stop(completed)
        let stops = await stub.stops
        XCTAssertEqual(stops, ["other-client"])
    }

    @MainActor func testRestartRequiresSuccessfulDuplicateCheckAndConfirmedFinishedState() async {
        var completed = active
        completed.dvrState = "completed"
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: completed, refuseActiveCheck: true)
        recorder.configure(stub)
        await recorder.refreshAvailability()
        await recorder.record(completed)
        let requests = await stub.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertNotNil(recorder.errors[Recorder.key(completed)])
        XCTAssertTrue(recorder.canRecord(completed), "A failed check can be retried")

        let unconfirmed = RecordingStub(profiles: [.init(uuid: "default")], event: active,
                                       entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "scheduled"))
        recorder.configure(unconfirmed)
        await recorder.refreshAvailability()
        await recorder.stop(active)
        XCTAssertTrue(recorder.stopped.isEmpty)
        XCTAssertFalse(recorder.canRecord(active))
        XCTAssertNotNil(recorder.errors[Recorder.key(active)])
    }

    @MainActor func testStatusRefreshRecoversCompletedStateAndDiscardsOldConnectionResults() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: active,
                                 entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "completed"))
        recorder.configure(stub)
        await recorder.refreshAvailability()
        XCTAssertFalse(recorder.canRecord(active))
        await recorder.refreshRecording(active)
        XCTAssertTrue(recorder.canRecord(active))
        XCTAssertFalse(recorder.isRecording(active))
        await recorder.record(active)
        XCTAssertEqual(recorder.recording(for: active).dvrUuid, "recording-id")
        XCTAssertTrue(recorder.isRecording(active), "Direct DVR state must win over stale EPG state")
        let task = Task { await recorder.refreshRecording(active) }
        await Task.yield()
        recorder.configure(nil)
        await task.value
        XCTAssertTrue(recorder.entries.isEmpty)
    }

    @MainActor func testStatusRefreshFindsRestartedRecordingAfterRelaunchWithStaleEPG() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: active,
                                 entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "completed"))
        await stub.seedRecording(.init(uuid: "restarted", channel: "channel", broadcast: 42, sched_status: "recording"))
        recorder.configure(stub)
        await recorder.refreshAvailability()
        await recorder.refreshRecording(active)
        XCTAssertTrue(recorder.isRecording(active))
        XCTAssertFalse(recorder.canRecord(active))
        XCTAssertEqual(recorder.recording(for: active).dvrUuid, "restarted")
        await recorder.stop(active)
        let stops = await stub.stops
        XCTAssertEqual(stops, ["restarted"])
        XCTAssertTrue(recorder.canRecord(active))
    }

    @MainActor func testStaleOrUnrelatedUUIDCannotStopAnotherRecording() async {
        let recorder = Recorder(now: { self.now })
        for entry in [RecordingEntry(uuid: "different", channel: "channel", broadcast: 42, sched_status: "recording"),
                      RecordingEntry(uuid: "existing", channel: "other-channel", broadcast: 42, sched_status: "recording"),
                      RecordingEntry(uuid: "existing", channel: "channel", broadcast: 43, sched_status: "recording")] {
            let stub = RecordingStub(profiles: [], event: active, entry: entry)
            recorder.configure(stub)
            await recorder.stop(active)
            let stops = await stub.stops
            XCTAssertTrue(stops.isEmpty)
            XCTAssertTrue(recorder.stopped.isEmpty)
            XCTAssertNotNil(recorder.errors[Recorder.key(active)])
        }
    }

    @MainActor func testAlreadyFinishedAndFailedStopsReportServerState() async {
        let recorder = Recorder(now: { self.now })
        let finished = RecordingStub(profiles: [], event: active,
                                     entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "completed"))
        recorder.configure(finished)
        await recorder.stop(active)
        let stops = await finished.stops
        XCTAssertTrue(stops.isEmpty)
        XCTAssertTrue(recorder.stopped.contains("existing"))
        for refuse in [false, true] {
            let rejected = RecordingStub(profiles: [], event: active,
                                         entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "recording"),
                                         keepRunning: true, refuseStop: refuse)
            recorder.configure(rejected)
            await recorder.stop(active)
            XCTAssertTrue(recorder.isRecording(active))
            XCTAssertFalse(recorder.stopped.contains("existing"))
            XCTAssertTrue(recorder.pending.isEmpty)
            XCTAssertNotNil(recorder.errors[Recorder.key(active)])
        }
    }

    @MainActor func testConnectionChangeWhileStoppingDoesNotMutateOldServer() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [], event: active,
                                 entry: .init(uuid: "existing", channel: "channel", broadcast: 42, sched_status: "recording"))
        recorder.configure(stub)
        let task = Task { await recorder.stop(active) }
        for _ in 0..<100 where recorder.pending.isEmpty { await Task.yield() }
        XCTAssertFalse(recorder.pending.isEmpty)
        recorder.configure(nil)
        await task.value
        let stops = await stub.stops
        XCTAssertTrue(stops.isEmpty)
        XCTAssertTrue(recorder.stopped.isEmpty)
        XCTAssertTrue(recorder.pending.isEmpty)
    }

    @MainActor func testDefaultProfileAndDoubleClickCreateOneRecording() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "other", name: "Other"), .init(uuid: "default")], event: event)
        recorder.configure(stub)
        await recorder.refreshAvailability()
        async let first: Void = recorder.record(event)
        await recorder.record(event)
        await first
        let requests = await stub.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.0, 42)
        XCTAssertEqual(requests.first?.1, "default")
        XCTAssertTrue(recorder.submitted.contains(Recorder.key(event)))
        XCTAssertFalse(recorder.canRecord(event))
    }

    @MainActor func testDeletedRecordingIsNotRetainedAsCurrentProgrammeHistory() async {
        let recorder = Recorder(now: { self.now })
        let stub = RecordingStub(profiles: [.init(uuid: "default")], event: event)
        recorder.configure(stub)
        await recorder.refreshAvailability()
        await recorder.record(event)
        await recorder.stop(event)
        XCTAssertTrue(recorder.canRestart(event))
        recorder.forgetRecording(uuid: "recording-id")
        XCTAssertTrue(recorder.canRecord(event))
        XCTAssertFalse(recorder.canRestart(event))
        XCTAssertFalse(recorder.recording(for: event).hasRecording)
        XCTAssertTrue(recorder.submitted.isEmpty)
    }

    @MainActor func testUnconfiguredProfilesAndEndedEventsDoNotRecord() async {
        let recorder = Recorder(now: { self.now })
        let unavailable = RecordingStub(profiles: [.init(uuid: "disabled", enabled: false), .init(uuid: "empty", storage: " ")], event: event)
        recorder.configure(unavailable)
        await recorder.refreshAvailability()
        XCTAssertNil(recorder.profile)
        XCTAssertNotNil(recorder.availabilityError)
        await recorder.record(event)
        let requests = await unavailable.requests
        XCTAssertTrue(requests.isEmpty)

        for fresh in [nil, Programme(eventId: 42, channelUuid: "channel", start: 50, stop: 140),
                      Programme(eventId: 43, channelUuid: "channel", start: 100, stop: 200),
                      Programme(eventId: 42, channelUuid: "other", start: 100, stop: 200)] as [Programme?] {
            let stub = RecordingStub(profiles: [.init(uuid: "default")], event: fresh)
            recorder.configure(stub)
            await recorder.refreshAvailability()
            await recorder.record(event)
            let attempts = await stub.requests
            XCTAssertTrue(attempts.isEmpty)
            XCTAssertNotNil(recorder.errors[Recorder.key(event)])
        }
    }

    @MainActor func testFreshEPGRecordingPreventsDuplicateAndConnectionChangeDiscardsResults() async {
        let recorder = Recorder(now: { self.now })
        var scheduled = event
        scheduled.dvrUuid = "existing"
        scheduled.dvrState = "scheduled"
        let existing = RecordingStub(profiles: [.init(uuid: "default")], event: scheduled)
        recorder.configure(existing)
        await recorder.refreshAvailability()
        await recorder.record(event)
        let requests = await existing.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(recorder.submitted.contains(Recorder.key(event)))

        let changed = RecordingStub(profiles: [.init(uuid: "default")], event: event)
        recorder.configure(changed)
        await recorder.refreshAvailability()
        let task = Task { await recorder.record(event) }
        for _ in 0..<100 where recorder.pending.isEmpty { await Task.yield() }
        XCTAssertFalse(recorder.pending.isEmpty, "Change the connection while EPG validation is in flight")
        recorder.configure(nil)
        await task.value
        let attempts = await changed.requests
        XCTAssertTrue(attempts.isEmpty)
        XCTAssertTrue(recorder.pending.isEmpty)
        XCTAssertTrue(recorder.submitted.isEmpty)
    }

    func testEPGRecordingStatusAndCreationResponse() throws {
        let current = try JSONDecoder().decode(Programme.self, from: Data(#"{"eventId":42,"channelUuid":"channel","start":100,"stop":200,"dvrUuid":"existing","dvrState":"recording"}"#.utf8))
        XCTAssertTrue(current.hasRecording)
        XCTAssertTrue(current.recordingIsActive)
        var failed = current
        failed.dvrState = "recordingError"
        XCTAssertTrue(failed.recordingHasError)
        XCTAssertFalse(failed.recordingIsActive)
        XCTAssertFalse(current.isCurrent(at: Date(timeIntervalSince1970: 200)))
        for json in [#"{}"#, #"{"uuid":[]}"#, #"{"uuid":[""]}"#] {
            XCTAssertNil(try JSONDecoder().decode(CreatedRecording.self, from: Data(json.utf8)).identifier)
        }
    }
}

private final class RecordingURLProtocol: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.respond!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class RecordingAPITests: XCTestCase {
    private func client() -> API {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        return API(connection: Connection(address: "http://localhost:9981/tvh", username: "test", password: "secret"), configuration: configuration)
    }

    func testUpcomingProbeMatchesProgrammeAndChannelAndIgnoresFinishedFiles() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        RecordingURLProtocol.respond = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/tvh/api/dvr/entry/grid_upcoming")
            return (200, Data(#"{"total":7,"entries":[{"uuid":"new-active","channel":"channel","broadcast":42,"sched_status":"recording"},{"uuid":"timer","channel":"channel","broadcast":42,"sched_status":"scheduled"},{"uuid":"old","channel":"channel","broadcast":42,"sched_status":"completed"},{"uuid":"wrong-channel","channel":"other","broadcast":42,"sched_status":"recording"},{"uuid":"other-event","channel":"channel","broadcast":43,"sched_status":"recording"},{"uuid":"known","channel":"channel","sched_status":"recording"},{"uuid":"unknown-event","channel":"channel","sched_status":"recording"}]}"#.utf8))
        }
        let event = Programme(eventId: 42, channelUuid: "channel", start: 100, stop: 200, dvrUuid: "known")
        let active = try await api.activeRecordings(for: event)
        XCTAssertEqual(Set(active.map(\.uuid)), ["new-active", "timer", "known"])
    }

    func testRunningPlaybackTargetsUseCurrentAiringAndPlayableServerFile() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        let id = String(repeating: "a", count: 32)
        let now = Int(Date().timeIntervalSince1970)
        let event = Programme(eventId: 42, channelUuid: "station", start: Double(now - 300),
                              stop: Double(now + 600), dvrUuid: id)
        var size = 1234
        var state = "recording"
        RecordingURLProtocol.respond = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            if request.url?.path == "/tvh/api/epg/events/grid" {
                return (200, Data(#"{"entries":[{"channelUuid":"station","eventId":42,"start":\#(now - 300),"stop":\#(now + 600)}]}"#.utf8))
            }
            XCTAssertTrue(["/tvh/api/idnode/load", "/tvh/api/dvr/entry/grid_upcoming"].contains(request.url?.path))
            return (200, Data(#"{"entries":[{"uuid":"\#(id)","channel":"station","broadcast":42,"playposition":120,"sched_status":"\#(state)","filesize":\#(size)}]}"#.utf8))
        }
        let targets: [RunningRecordingTarget] = [.programme(event), .channel("station"), .recording(id)]
        for target in targets {
            let item = try await target.resolve(on: api)
            XCTAssertEqual(item?.id, id)
            XCTAssertEqual(item?.progress.position, 120)
        }
        for unavailableState in ["recording", "scheduled", "completed"] {
            size = unavailableState == "recording" ? 0 : 1234
            state = unavailableState
            for target in targets {
                let item = try await target.resolve(on: api)
                XCTAssertNil(item)
            }
        }
    }

    func testRunningPlaybackDisambiguatesPaddingAndManualRecordings() {
        let now = Date(timeIntervalSince1970: 140)
        let event = Programme(eventId: 11, channelUuid: "A", start: 100, stop: 200, dvrUuid: "old")
        func item(_ id: String, _ channel: String, _ broadcast: Int?, _ start: Double, _ stop: Double) -> SavedRecording {
            SavedRecording(uuid: id, channel: channel, broadcast: broadcast, start: start, stop: stop,
                           filesize: 500, sched_status: "recording")
        }
        let previous = item("old", "A", 10, 10, 100)
        let next = item("next", "A", 12, 200, 300)
        let other = item("other", "B", 11, 100, 200)
        let manual = item("manual", "A", nil, 120, 170)
        let exact = item("exact", "A", nil, 100, 200)
        let broadcast = item("linked", "A", 11, 100, 200)
        let wrong = [previous, next, other, item("overrun", "A", nil, 50, 100)]
        func match(_ entries: [SavedRecording]) -> String? {
            RunningRecordingTarget.match(event, in: entries, at: now)?.id
        }
        XCTAssertNil(match(wrong))
        XCTAssertEqual(match(wrong + [manual]), manual.id)
        XCTAssertNil(match([manual, item("overlapping", "A", nil, 135, 250)]))
        XCTAssertEqual(match([manual, exact]), exact.id)
        XCTAssertEqual(match(wrong + [exact, broadcast]), broadcast.id)
        XCTAssertNil(RunningRecordingTarget.match(event, in: [broadcast], at: event.stopDate))
    }

    func testPOSTUsesEventIdentityAndFormBodyAndRequiresConfirmationUUID() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        var response = #"{"uuid":["recording-uuid"]}"#
        RecordingURLProtocol.respond = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/tvh/api/dvr/entry/create_by_event")
            XCTAssertNil(request.url?.query)
            XCTAssertNil(request.url?.password)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=utf-8")
            let data: Data
            if let body = request.httpBody { data = body }
            else {
                let stream = try XCTUnwrap(request.httpBodyStream)
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = stream.read(&buffer, maxLength: buffer.count)
                data = Data(buffer.prefix(max(0, count)))
            }
            let body = String(decoding: data, as: UTF8.self)
            XCTAssertTrue(body.contains("event_id=42"))
            XCTAssertTrue(body.contains("config_uuid=profile%2Btest"))
            XCTAssertFalse(body.contains("secret"))
            return (200, Data(response.utf8))
        }
        let uuid = try await api.recordProgramme(eventID: 42, profileID: "profile+test")
        XCTAssertEqual(uuid, "recording-uuid")
        response = #"{}"#
        do { _ = try await api.recordProgramme(eventID: 42, profileID: "profile+test"); XCTFail("Empty success must not confirm a recording") }
        catch { XCTAssertTrue(error is AppError) }
    }

    func testManualRecordingSendsIndependentTimesProfileAndPaddingInOneRequest() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        let date = Date(timeIntervalSince1970: 1_800_000_000.75)
        var creations = 0
        var expectedStart = 1_800_000_000
        var expectedPreRoll: Int?
        RecordingURLProtocol.respond = { request in
            creations += 1
            let conf = try Self.recordingConfiguration(request)
            XCTAssertEqual(conf["channel"] as? String, "test-channel")
            XCTAssertEqual(conf["config_name"] as? String, "profile+custom")
            XCTAssertEqual(conf["disp_title"] as? String, "Manuelle Aufnahme auf Test & TV")
            XCTAssertEqual(conf["start"] as? Int, expectedStart)
            XCTAssertEqual(conf["stop"] as? Int, expectedStart + 1_020)
            XCTAssertEqual(conf["start_extra"] as? Int, expectedPreRoll)
            XCTAssertEqual(conf["stop_extra"] as? Int, -2)
            XCTAssertNil(conf["broadcast"])
            return (200, Data(#"{"uuid":"manual-uuid"}"#.utf8))
        }
        let channel = Channel(uuid: "test-channel", name: "Test & TV")
        let options = RecordingOptions(profileID: "profile+custom", postRoll: 0)
        let id = try await api.recordManually(.init(channel: channel, start: nil, duration: 17),
                                              options: options, language: .german, now: date)
        XCTAssertEqual(id, "manual-uuid")
        do {
            _ = try await api.recordManually(.init(channel: channel, start: date, duration: 17),
                                             options: options, language: .german, now: date)
            XCTFail("An expired scheduled start must not create an immediate entry")
        } catch { XCTAssertTrue(error is AppError) }
        XCTAssertEqual(creations, 1)

        expectedStart += 3_600
        expectedPreRoll = 3
        let plannedID = try await api.recordManually(.init(channel: channel, start: date.addingTimeInterval(3_600), duration: 17),
                                                     options: .init(profileID: options.profileID, preRoll: 3, postRoll: 0),
                                                     language: .german, now: date)
        XCTAssertEqual(plannedID, "manual-uuid")
        XCTAssertEqual(creations, 2)
    }

    func testProgrammeWithCustomPaddingRetainsItsBroadcastAndLanguage() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        RecordingURLProtocol.respond = { request in
            let conf = try Self.recordingConfiguration(request)
            XCTAssertEqual(conf["broadcast"] as? Int, 42)
            XCTAssertEqual(conf["channel"] as? String, "channel")
            XCTAssertEqual(conf["config_name"] as? String, "custom")
            XCTAssertEqual(conf["start"] as? Int, 100)
            XCTAssertEqual(conf["stop"] as? Int, 200)
            XCTAssertEqual(conf["start_extra"] as? Int, 4)
            XCTAssertEqual(conf["stop_extra"] as? Int, 9)
            XCTAssertEqual(conf["subtitle"] as? [String: String], ["eng": "Episode subtitle"])
            return (200, Data(#"{"uuid":"epg-uuid"}"#.utf8))
        }
        let event = Programme(eventId: 42, channelUuid: "channel", start: 100, stop: 200,
                              title: "Episode", subtitle: "Episode subtitle")
        let id = try await api.recordProgramme(event, options: .init(profileID: "custom", preRoll: 4, postRoll: 9), language: .english)
        XCTAssertEqual(id, "epg-uuid")
    }

    private static func recordingConfiguration(_ request: URLRequest) throws -> [String: Any] {
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/tvh/api/dvr/entry/create")
        return try jsonForm(request, field: "conf")
    }

    private static func jsonForm(_ request: URLRequest, field: String) throws -> [String: Any] {
        let data: Data
        if let body = request.httpBody { data = body }
        else {
            let stream = try XCTUnwrap(request.httpBodyStream)
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = stream.read(&buffer, maxLength: buffer.count)
            data = Data(buffer.prefix(max(0, count)))
        }
        var form = URLComponents()
        form.percentEncodedQuery = String(decoding: data, as: UTF8.self)
        let conf = try XCTUnwrap(form.queryItems?.first(where: { $0.name == field })?.value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(conf.utf8)) as? [String: Any])
    }

    func testRecorderPrivilegeProbeBlocksConfigurationForAnAdminWithoutRecorderRights() async {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        RecordingURLProtocol.respond = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/tvh/api/dvr/entry/grid_upcoming")
            return (403, Data())
        }
        do { _ = try await api.recordingProfiles(); XCTFail("Recorder privilege is required") }
        catch { XCTAssertTrue(error is AppError) }
    }

    func testExtensionsAccumulateOnInheritedPaddingWithoutCountingSplitBroadcastTwice() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        let uuid = String(repeating: "a", count: 32)
        let stop = Int(Date().timeIntervalSince1970) + 3600
        let segment = 600
        var padding = -1
        var updates = [Int]()
        RecordingURLProtocol.respond = { request in
            if request.httpMethod == "POST" {
                XCTAssertEqual(request.url?.path, "/tvh/api/idnode/save")
                let node = try Self.jsonForm(request, field: "node")
                XCTAssertEqual(Set(node.keys), ["uuid", "stop_extra"])
                XCTAssertEqual(node["uuid"] as? String, uuid)
                padding = try XCTUnwrap(node["stop_extra"] as? Int)
                updates.append(padding)
                if updates.count == 2 { throw URLError(.timedOut) } // Saved, but the reply was lost.
                return (200, Data("{}".utf8))
            }
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            let id = try XCTUnwrap(query?.first { $0.name == "uuid" }?.value)
            let row: [String: Any]
            switch id {
            case "channel": row = ["uuid": id, "dvr_pst_time": 0]
            case "profile": row = ["uuid": id, "post-extra-time": 7]
            default:
                XCTAssertEqual(id, uuid)
                row = ["uuid": uuid, "channel": "channel", "broadcast": 42, "config_name": "profile",
                       "sched_status": "recording", "stop": stop, "stop_extra": padding,
                       "stop_real": stop + segment + (padding == -1 ? 7 : padding) * 60]
            }
            return (200, try JSONSerialization.data(withJSONObject: ["entries": [row]]))
        }
        var expectedPadding = 7
        for increment in RecordingExtension.allCases {
            expectedPadding += increment.rawValue
            let end = try await api.extendRecording(uuid: uuid, by: increment)
            XCTAssertEqual(end.timeIntervalSince1970, Double(stop + segment + expectedPadding * 60))
        }
        XCTAssertEqual(updates, [12, 27, 57])
    }

    func testExtendingRunningTimeRuleMovesOnlyItsStop() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        let uuid = String(repeating: "b", count: 32)
        let original = Int(Date().timeIntervalSince1970) + 600
        var stop = original
        RecordingURLProtocol.respond = { request in
            if request.httpMethod == "POST" {
                let node = try Self.jsonForm(request, field: "node")
                XCTAssertEqual(Set(node.keys), ["uuid", "stop"])
                stop = try XCTUnwrap(node["stop"] as? Int)
                return (200, Data("{}".utf8))
            }
            let row: [String: Any] = ["uuid": uuid, "stop": stop, "stop_real": stop,
                                      "timerec": "rule", "sched_status": "recording"]
            return (200, try JSONSerialization.data(withJSONObject: ["entries": [row]]))
        }
        let end = try await api.extendRecording(uuid: uuid, by: .fifteen)
        XCTAssertEqual(end.timeIntervalSince1970, Double(original + 900))
    }

    func testExtensionRequiresRunningEntryBeforeWriteAndVerifiedEndAfterWrite() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        let uuid = String(repeating: "c", count: 32)
        let stop = Int(Date().timeIntervalSince1970) + 600
        var reads = 0, writes = 0
        var finishBeforeSave = true
        RecordingURLProtocol.respond = { request in
            if request.httpMethod == "POST" {
                writes += 1
                return (200, Data("{}".utf8)) // Successful HTTP response, unchanged entry.
            }
            reads += 1
            let row: [String: Any] = ["uuid": uuid, "stop": stop, "stop_real": stop,
                                      "sched_status": finishBeforeSave && reads >= 2 ? "completed" : "recording"]
            return (200, try JSONSerialization.data(withJSONObject: ["entries": [row]]))
        }
        for expected in ["extendRecordingUnavailable", "extendRecordingUnconfirmed"] {
            do {
                _ = try await api.extendRecording(uuid: uuid, by: .thirty)
                XCTFail("An ended or unchanged recording must not report success")
            } catch AppError.message(let key, _) { XCTAssertEqual(key, expected) }
            XCTAssertEqual(writes, finishBeforeSave ? 0 : 1)
            finishBeforeSave = false
        }
    }

    func testStopUsesGracefulEndpointAndReadsDVRStateByUUID() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        var stopCount = 0
        RecordingURLProtocol.respond = { request in
            let path = request.url!.path
            if request.httpMethod == "POST" {
                XCTAssertEqual(path, "/tvh/api/dvr/entry/stop")
                XCTAssertNil(request.url?.query)
                let stream = request.httpBodyStream
                stream?.open(); defer { stream?.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = stream?.read(&buffer, maxLength: buffer.count) ?? 0
                let body = request.httpBody ?? Data(buffer.prefix(max(0, count)))
                XCTAssertEqual(String(decoding: body, as: UTF8.self), "uuid=existing")
                stopCount += 1
                return (200, Data(#"{"success":1}"#.utf8))
            }
            XCTAssertEqual(path, "/tvh/api/idnode/load")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertTrue(query.contains(URLQueryItem(name: "uuid", value: "existing")))
            XCTAssertTrue(query.contains(URLQueryItem(name: "grid", value: "1")))
            return (200, Data(#"{"entries":[{"uuid":"existing","channel":"channel","broadcast":42,"sched_status":"recording"}]}"#.utf8))
        }
        let entry = try await api.recordingStatus(uuid: "existing")
        XCTAssertTrue(entry?.isRunning == true)
        try await api.stopRecording(uuid: "existing")
        XCTAssertEqual(stopCount, 1)
    }

    func testRebookingCancelsOnlyAfterVerifiedNewTimer() async throws {
        let api = client()
        defer { api.close(); RecordingURLProtocol.respond = nil }
        let oldID = String(repeating: "a", count: 32)
        let newID = String(repeating: "b", count: 32)
        let t = Int(Date().timeIntervalSince1970) + 3600
        let old = SavedRecording(uuid: oldID, channel: "tv", broadcast: 11,
                                 start: Double(t), stop: Double(t + 300), sched_status: "scheduled")
        let event = Programme(eventId: 12, channelUuid: "tv", start: Double(t + 600), stop: Double(t + 900))
        let reception = PlanReception(inputs: [Input(uuid: "one", input: "DVB-S")],
                                      channels: [Channel(uuid: "tv", name: "One", services: ["svc"])],
                                      choices: [StreamChoice(service: Service(uuid: "svc", multiplex_uuid: "mux"),
                                                             name: "One", mapped: true, multiplex: nil)])
        for confirmed in [false, true] {
            var writes = [String]()
            var verified = false
            RecordingURLProtocol.respond = { request in
                let path = try XCTUnwrap(request.url?.lastPathComponent)
                let json: String
                switch path {
                case "grid_upcoming":
                    let first = #"{"uuid":"\#(oldID)","channel":"tv","broadcast":11,"start":\#(t),"stop":\#(t+300),"sched_status":"scheduled"}"#
                    let second = #"{"uuid":"\#(newID)","channel":"tv","broadcast":12,"start":\#(t+600),"stop":\#(t+900),"sched_status":"scheduled"}"#
                    verified = confirmed && writes.contains("create_by_event")
                    let items = verified ? first + "," + second : first
                    json = #"{"entries":[\#(items)]}"#
                case "grid":
                    json = #"{"entries":[{"uuid":"profile","name":""}]}"#
                case "load":
                    json = #"{"entries":[{"eventId":12,"channelUuid":"tv","start":\#(t+600),"stop":\#(t+900)}]}"#
                case "create_by_event":
                    writes.append(path)
                    json = #"{"uuid":"\#(newID)"}"#
                case "cancel":
                    XCTAssertTrue(verified)
                    writes.append(path)
                    json = "{}"
                default: throw URLError(.unsupportedURL)
                }
                return (200, Data(json.utf8))
            }
            do {
                try await api.replaceTimer(old, by: event, reception: reception)
                XCTAssertTrue(confirmed)
            } catch {
                if confirmed { throw error }
                XCTAssertEqual(error.localizedDescription, L10n.text("forecastBoth"))
            }
            XCTAssertEqual(writes, confirmed ? ["create_by_event", "cancel"] : ["create_by_event"])
        }
    }
}
