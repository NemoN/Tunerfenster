import XCTest
@testable import Tunerfenster

final class ExpansionTests: XCTestCase {

    func testChannelGroupWrapsAndDoesNotPreloadItself() {
        let a = TVChannelRow(channel: Channel(uuid: "a", name: "Alpha"))
        let b = TVChannelRow(channel: Channel(uuid: "b", name: "Beta"))
        XCTAssertEqual([a,b].adjacentChannel("b", 1)?.uuid, "a")
        XCTAssertEqual([a,b].adjacentChannel("a", -1)?.uuid, "b")
        XCTAssertNil([a].adjacentChannel("a", 1))
        XCTAssertEqual([a].adjacentChannel("b", 1)?.uuid, "a")
    }

    func testOutputStallsAndRetryBudget() {
        var watch = PlaybackHealth()
        XCTAssertNil(watch.observe(video: 1, audio: nil, now: 0))
        XCTAssertNil(watch.observe(video: 2, audio: 1, now: 12))
        XCTAssertEqual(watch.observe(video: 3, audio: 1, now: 24), .audio)
        for t in [30.0, 60, 90, 240] {
            XCTAssertNil(watch.observe(video: 4, audio: nil, now: t))
            XCTAssertEqual(watch.observe(video: 4, audio: nil, now: t + 15), t == 90 ? nil : .video)
            watch.suspend()
        }
    }

    func testPlayerGuideMarksOneProgrammeAtBoundary() {
        let events = [Programme(eventId: 1, channelUuid: "a", start: 5, stop: 10),
                      Programme(eventId: 2, channelUuid: "a", start: 10, stop: 15)]
        XCTAssertEqual(events.filter { $0.isCurrent(at: Date(timeIntervalSince1970: 10)) }.map(\.id), [2])
    }

    func testVideoWindowHonoursChromeAndScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let result = VideoWindowLayout.fit(frame: CGRect(x: 50, y: 0, width: 900, height: 600),
            video: CGSize(width: 800, height: 550), ratio: 4.0/3, screen: screen, minimum: .zero)
        XCTAssertEqual(result.height, 650)
        XCTAssertTrue(screen.contains(result))
    }

    func testForecastRollsAndMuxSharing() {
        let routes: [String: RecordingForecast.Route] = ["a": .init(mux: "A", inputs: ["sat"]),
                                                        "b": .init(mux: "B", inputs: ["sat"])]
        let first = SavedRecording(uuid: "1", channel: "a", start: 100, stop: 200, stop_extra: 1)
        var other = SavedRecording(uuid: "2", channel: "a", start: 200, stop: 300)
        func plan() -> RecordingForecast {
            RecordingForecast([first, other], routes: routes, now: Date(timeIntervalSince1970: 0), megabits: 8)
        }
        XCTAssertTrue(plan().conflicts.isEmpty)
        XCTAssertEqual(plan().bytes, 260_000_000)
        other.channel = "b"
        XCTAssertEqual(plan().conflicts, ["1", "2"])
        other.start = 260
        XCTAssertTrue(plan().conflicts.isEmpty)
        XCTAssertTrue(RecordingForecast.canAssign([["c", "s"], ["c"]]))
        XCTAssertFalse(RecordingForecast.canAssign([["c"], ["c"]]))
    }

    func testOutageRequiresConsecutiveBusySamples() {
        let date = Date()
        var input = Input(uuid: "id", input: "=x,\"test\"", subs: 1, signal: 65535, signal_scale: 1, bps: 0)
        let first = ReceptionPoint(input, at: date, previous: nil)
        XCTAssertFalse(first.outage)
        XCTAssertEqual(first.signal, 100)
        XCTAssertTrue(first.csv.contains("\"'=x,\"\"test\"\"\""))
        XCTAssertTrue(ReceptionPoint(input, at: date.addingTimeInterval(30), previous: first).outage)
        XCTAssertFalse(ReceptionPoint(input, at: date.addingTimeInterval(200), previous: first).outage)
        input.subs = 0
        XCTAssertFalse(ReceptionPoint(input, at: date.addingTimeInterval(30), previous: first).outage)
    }

    func testRemoteSetupDoesNotQueryPrivateAPIs() {
        let remote = Connection(address: "https://example.test", username: "", password: "", remoteAccess: true)
        XCTAssertEqual(ServiceCheck.available(for: remote), [.http, .guide])
        XCTAssertEqual(ServiceCheck.available(for: Connection(address: "http://example.test", username: "", password: "")),
                       [.http, .guide, .htsp, .dvr])
    }

    func testAdditionalLanguagesRenderDynamicMessages() {
        for language in [AppLanguage.french, .dutch, .spanish, .italian] {
            let message = L10n.text("httpError", arguments: ["400", "test"], language: language)
            XCTAssertNotEqual(message, L10n.text("httpError", arguments: ["400", "test"], language: .english))
            XCTAssertTrue(message.contains("400"))
            XCTAssertTrue(message.contains("test"))
        }
    }

    func testSeenFilterIncludesServerAndLocalMarks() {
        let seen = SavedRecording(uuid: "seen", playcount: 1)
        let started = SavedRecording(uuid: "partial", playposition: 95)
        let snapshot = RecordingListSnapshot(items: [seen, started], storageRoots: [], sort: .dateNewest, term: "")
        var filters = RecordingFilters(watch: .seen)
        XCTAssertEqual(filters.results(in: snapshot, local: { _ in false }, progress: { $0.progress }).map(\.id), ["seen"])
        filters.onMac = true
        XCTAssertTrue(filters.results(in: snapshot, local: { _ in false }, progress: { $0.progress }).isEmpty)
    }

    @MainActor func testHistoryPrunesExpiredSamplesAndKeepsTunersSeparate() {
        let history = ReceptionHistory()
        let start = Date()
        let a = Input(uuid: "a", input: "A", subs: 1, bps: 0)
        let b = Input(uuid: "b", input: "B", subs: 1, bps: 4_000_000)
        history.sample([a, b], now: start)
        history.sample([a, b], now: start.addingTimeInterval(2))
        XCTAssertEqual(history.points.count, 2)
        history.sample([b, a], now: start.addingTimeInterval(30))
        XCTAssertEqual(history.points.filter(\.outage).map(\.tuner), ["A"])
        history.sample([b], now: start.addingTimeInterval(86500))
        XCTAssertTrue(history.points.contains(where: { $0.tuner == "A" && $0.outage }))
        history.sample([b], now: start.addingTimeInterval(32 * 86400))
        XCTAssertEqual(history.points.count, 1)
        XCTAssertEqual(history.points[0].mbps, 4)
    }

    func testForecastUsesEffectiveServerTimesOnce() {
        let item = SavedRecording(uuid: "dvr", channel: "channel", start: 1000, stop: 2000, start_real: 880,
                                  start_extra: 2, stop_extra: 1, stop_real: 2060)
        let plan = RecordingForecast([item], routes: [:], now: Date(timeIntervalSince1970: 0), megabits: 1)
        XCTAssertEqual(plan.slots.first?.interval.duration, 1180)
        XCTAssertEqual(plan.unknown, ["dvr"])
        XCTAssertTrue(plan.conflicts.isEmpty)
    }

    func testPausedCounterDoesNotBecomeAStall() {
        var watch = PlaybackHealth()
        XCTAssertNil(watch.observe(video: 0, audio: 1, now: 0))
        watch.suspend()
        XCTAssertNil(watch.observe(video: 0, audio: 1, now: 500))
        XCTAssertNil(watch.observe(video: 3, audio: nil, now: 520))
    }

    func testPictureSettingsAndFormat() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let a = SubtitleSource.channel(server: "1", id: "A")
        let b = SubtitleSource.channel(server: "2", id: "A")
        let custom = PicturePreferences(deinterlacing: .yadif2x, hardware: false, aspect: .wide, delay: -250)
        custom.save(a, in: store)
        XCTAssertEqual(PicturePreferences.read(a, in: store).delayUS, -250000)
        XCTAssertEqual(PicturePreferences.read(b, in: store).deinterlacing, .auto)
        XCTAssertTrue(custom.options.contains(":avcodec-hw=none"))
        let data = Data(count: 60)
        var info = data.withUnsafeBytes { StreamStatistics(buffer: $0, width: 1920, height: 1080) }
        XCTAssertNil(info.videoMode)
        info.scan = 1
        info.fps = 25
        XCTAssertEqual(info.videoMode, "1080i50")
        info.scan = 0
        XCTAssertEqual(info.videoMode, "1080p25")
    }


    func testBufferExportAlignsAndDoesNotAdvanceWhenOverwritten() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer(capacity: 188 * 15))
        var bytes = Data(repeating: 0, count: 188 * 5)
        for i in 0..<5 { bytes[i * 188] = 0x47 }
        buffer.append(bytes, at: 1)
        buffer.append(bytes, at: 2)
        XCTAssertNil(buffer.exportReader(from: 0, until: 3))
        let reader = try XCTUnwrap(buffer.exportReader(from: 1, until: 1.99))
        let expired = try XCTUnwrap(buffer.exportReader(from: 1, until: 4))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try reader.export(to: file)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        buffer.append(bytes + bytes, at: 3)
        XCTAssertThrowsError(try expired.export(to: file))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testRunningRecordingOffsetAndScope() throws {
        let item = SavedRecording(uuid: "x", start: 100, start_real: 90, create: 110)
        XCTAssertEqual(item.liveDelay(position: 30, now: Date(timeIntervalSince1970: 200)), 60)
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set(3, forKey: "dvr.before")
        store.set(0, forKey: "dvr.a.before")
        store.set("custom", forKey: "dvr.a.profile")
        let config = RecordingDefaults(server: "a", store: store)
        let profile = try XCTUnwrap(config.preferred([.init(uuid: "default"), .init(uuid: "custom")]))
        XCTAssertEqual(profile.uuid, "custom")
        XCTAssertNil(config.options(profile, startsNow: true).preRoll)
        XCTAssertEqual(config.before, 0)
        XCTAssertEqual(RecordingDefaults(server: "b", store: store).before, 3)
    }


    func testSharedAlternativeAndHistory() {
        let alternate = RecordingForecast.Route(paths: ["a": ["sat"], "b": ["sat"], "c": ["cable"]])
        let first = RecordingForecast.Route(mux: "b", inputs: ["sat"])
        XCTAssertEqual(RecordingForecast.canReceive([alternate, first, .init(mux: "d", inputs: ["cable"])]), true)
        XCTAssertEqual(RecordingForecast.canReceive([alternate, first, .init(mux: "e", inputs: ["sat"])]), false)
        let old = SavedRecording(uuid: "old", channel: "one", duration: 100, filesize: 50000000)
        let job = SavedRecording(uuid: "new", channel: "one", start: 100, stop: 200)
        let plan = RecordingForecast([job], routes: ["one": first], now: Date(timeIntervalSince1970: 0),
                                     megabits: 8, history: [old])
        XCTAssertEqual(plan.bytes, 50000000)
        XCTAssertEqual(RecordingForecast.channelRates([old]), ["one": 4])
    }


    func testReconnectedWriterRejectsStalePacketsAndCompletion() throws {
        let ring = try XCTUnwrap(TimeshiftBuffer(capacity: 4096))
        let first = ring.beginWriter()
        ring.append(Data(count: 10), at: 1, writer: first)
        ring.finish(writer: first)
        let second = ring.beginWriter()
        ring.append(Data(count: 10), at: 2, writer: first)
        ring.finish(writer: first)
        ring.append(Data(count: 10), at: 3, writer: second)
        XCTAssertEqual(ring.range, 1...3)
        XCTAssertEqual(ring.receivedBytes, 20)
        XCTAssertFalse(PlaybackMetrics.canPreload(busy: 18, total: 20, reserved: 1))
        XCTAssertTrue(PlaybackMetrics.canPreload(busy: 10, total: 20, reserved: 0))
    }


    func testThirtyDayHistoryAndTransponderIssues() {
        let now = Date(timeIntervalSince1970: 1800000000)
        let input = Input(uuid: "a", input: "T1", subs: 1, bps: 0)
        let old = ReceptionPoint(input, at: now.addingTimeInterval(-31 * 86400), previous: nil)
        let previous = ReceptionPoint(input, at: now.addingTimeInterval(-2 * 86400), previous: nil)
        var problem = ReceptionPoint(input, at: previous.time.addingTimeInterval(30), previous: previous)
        problem.mux = "mux"
        problem.channels = ["a","b"]
        let values = ReceptionHistory.compact([old, previous, problem], now: now)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(ReceptionIssue.summarize(values).first?.channels, ["a", "b"])
    }


    func testChannelVariantsFavoritesAndOrdering() {
        let base = Channel(uuid: "a", name: "One", number: 12.1)
        let hd = Channel(uuid: "b", name: "One HD", number: 12.2)
        let uhd = Channel(uuid: "c", name: "One UHD")
        let rows = [base, hd, uhd].map(TVChannelRow.init)
        var library = ChannelLibrary()
        library.order = ["b", "c"]
        XCTAssertEqual(library.sorted(rows).map(\.id), ["b","c","a"])
        library.preferHD = true
        XCTAssertEqual(library.sorted(rows).map(\.id), ["c"])
        library.hidden = ["c"]
        XCTAssertEqual(library.sorted(rows).map(\.id), ["b"])
        library.groups = [.init(name: "Local", members: ["a"])]
        XCTAssertEqual(library.sorted(rows, group: library.groups[0].id).map(\.id), ["a"])
        XCTAssertEqual(ChannelNumberMatch.find(12.2, in: [base, hd]) { _ in true }, .channel(hd))
    }


    func testSettingsArchiveAllowlistAndServerMapping() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set("excluded-value", forKey: "serverAddress")
        store.set("excluded-value", forKey: "tvheadendServersV1")
        store.set("de", forKey: "interfaceLanguage")
        let library = ChannelLibrary(groups: [.init(name: "Sport", members: ["a"])])
        store.set(try JSONEncoder().encode(library), forKey: ChannelLibrary.key("one"))
        let source = SubtitleSource.channel(server: "example", id: "channel")
        let fingerprint = SettingsArchive.digest(Data("example".utf8))
        let custom = PicturePreferences(deinterlacing: .bob, delay: -50)
        custom.save(source, in: store)
        let data = try SettingsArchive.capture(store, profiles: ["one": fingerprint]).encoded()
        store.removeObject(forKey: try XCTUnwrap(PicturePreferences.overrideKey(source)))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("excluded-value"))
        var value = try SettingsArchive.decode(data)
        try value.apply(store, profiles: ["two": fingerprint])
        XCTAssertEqual(PicturePreferences.read(source, in: store), custom)
        XCTAssertEqual(ChannelLibrary.read(server: "two", from: store), library)
        value.strings["serverAddress"] = "bad"
        XCTAssertThrowsError(try value.apply(store, profiles: [:]))
        XCTAssertEqual(store.string(forKey: "serverAddress"), "excluded-value")
    }

    func testWidgetBoundaryAndRouting() throws {
        let now = Date()
        let ended = WidgetProgramme(title: "old", start: now.addingTimeInterval(-10), stop: now)
        let current = WidgetProgramme(title: "new", start: now, stop: now.addingTimeInterval(10))
        let guide = WidgetGuide(server: "server", channel: "channel", name: "One", programmes: [ended,current])
        XCTAssertEqual(guide.visible(at: now), [current])
        XCTAssertEqual(DesktopTarget(url: try XCTUnwrap(guide.url)), .channel("server", "channel"))
        XCTAssertNil(DesktopTarget(identifier: "guide/server/-1"))
        XCTAssertNil(DesktopTarget(url: try XCTUnwrap(URL(string: "tunerfenster://watch/one/two/three"))))
    }


    func testIndependentCableTimerDoesNotInheritSatelliteConflict() {
        let routes: [String: RecordingForecast.Route] = [
            "one": .init(mux: "A", inputs: ["sat"]),
            "two": .init(mux: "B", inputs: ["sat"]),
            "three": .init(mux: "C", inputs: ["cable"])
        ]
        for channels in [["three", "one", "two"], ["one", "two", "three"]] {
            let jobs = channels.enumerated().map { index, name in
                SavedRecording(uuid: name, channel: name, start: 100 + Double(index), stop: 200)
            }
            let plan = RecordingForecast(jobs, routes: routes, now: Date(timeIntervalSince1970: 0), megabits: 1)
            XCTAssertEqual(plan.conflicts, ["one", "two"])
        }
    }


    func testSharedSettingsRejectAConcurrentWrite() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try SettingsArchive().encoded()
        try await SettingsFile.write(original, to: url)
        var newer = SettingsArchive()
        newer.strings["interfaceLanguage"] = "it"
        let changed = try newer.encoded()
        try await SettingsFile.write(changed, to: url, replacing: original)
        do {
            try await SettingsFile.write(original, to: url, replacing: original)
            XCTFail("Stale settings overwrite")
        } catch { XCTAssertEqual(error.localizedDescription, L10n.text("settingsSyncConflict")) }
        let actual = try await SettingsFile.read(url)
        XCTAssertEqual(actual, changed)
        newer.strings["interfaceLanguage"] = "zzz"
        XCTAssertThrowsError(try SettingsArchive.decode(newer.encoded()))
    }


    func testLocalGuideGroupsStayOnTheMacAndExcludeHiddenChannels() {
        var query = GuideQuery(day: Date(), tag: "local-1", nowOnly: true, localChannels: ["one"])
        let one = Programme(eventId: 1, channelUuid: "one", start: 5, stop: 10)
        let two = Programme(eventId: 2, channelUuid: "two", start: 5, stop: 10)
        XCTAssertEqual([one, two].filter(query.eventFilter()), [one])
        XCTAssertFalse(query.items(language: .english, offset: 0).contains { $0.name == "channelTag" })
        query.localChannels = []
        XCTAssertFalse(query.eventFilter()(one))
        query.tag = "tvheadend-group"
        XCTAssertTrue(query.items(language: .english, offset: 0).contains {
            $0.name == "channelTag" && $0.value == "tvheadend-group"
        })
    }

    @MainActor func testSystemActionsReachTheDesktopRouter() async throws {
        let requests = DesktopRequests.shared
        defer { requests.current = nil }
        let watch = WatchChannelIntent()
        watch.channel = "12.5"
        _ = try await watch.perform()
        XCTAssertEqual(requests.current?.action, .tune("12.5"))
        _ = try await OpenGuideIntent().perform()
        XCTAssertEqual(requests.current?.action, .guide)
        let search = FindProgrammeIntent()
        search.term = "Reportage"
        _ = try await search.perform()
        XCTAssertEqual(requests.current?.action, .search("Reportage"))
    }

}
