import XCTest
import SwiftUI
@testable import Tunerfenster

final class GuideAndSearchTests: XCTestCase {
    @MainActor func testReturnAfterTenMinutesAndServerIsolation() {
        let now = Date()
        XCTAssertFalse(GuideSession.shouldRefresh(since: nil, now: now))
        XCTAssertFalse(GuideSession.shouldRefresh(since: now.addingTimeInterval(-599.9), now: now))
        XCTAssertTrue(GuideSession.shouldRefresh(since: now.addingTimeInterval(-600), now: now))
        let first = Monitor(), second = Monitor()
        first.guideSession.selectedID = 57
        first.guideSession.day = now.addingTimeInterval(86400)
        first.guideSession.manualSelection = true
        XCTAssertNil(second.guideSession.selectedID)
        first.guideSession.returnToNow(now)
        XCTAssertNil(first.guideSession.selectedID)
        XCTAssertFalse(first.guideSession.manualSelection)
        XCTAssertTrue(first.guideSession.navigation.isToday)
        XCTAssertEqual(first.guideSession.day, Calendar.current.startOfDay(for: now))
    }

    @MainActor func testGuideRestoresScrolledTimeAndChannelAcrossViewsAndDateChanges() throws {
        _ = NSApplication.shared
        let monitor = Monitor()
        let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400 * 2)
        let channels = (0..<40).map { Channel(uuid: "id\($0)", name: "TV \($0)", number: Double($0 + 1)) }
        func grid(_ day: Date, dropping: Int = 0) -> GuideTimeline {
            let start = Calendar.current.startOfDay(for: day).timeIntervalSince1970
            let events = channels.enumerated().dropFirst(dropping).map { i, channel in
                Programme(eventId: i + 1, channelUuid: channel.uuid, start: start + 3600, stop: start + 22 * 3600)
            }
            return GuideTimeline(day: day, events: events, channels: channels)
        }
        let target = GuideNavigation(target: date, isToday: false)
        let frame = CGRect(x: 0, y: 0, width: 775, height: 330)
        func update(_ view: GuideNativeTimeline, timeline: GuideTimeline, navigation: GuideNavigation, ready: Bool = true) {
            view.update(timeline: timeline, monitor: monitor, selectedID: monitor.guideSession.selectedID, dataReady: ready,
                        navigation: navigation, hasLiveStream: false, recordingIndex: nil, clockFormat: .twentyFourHour,
                        language: .german, select: { monitor.guideSession.selectedID = $0 }, playChannel: { _ in XCTFail() })
            view.layout()
        }
        let view = GuideNativeTimeline(frame: frame)
        update(view, timeline: grid(date), navigation: target)
        let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: NSPoint(x: 1660, y: 495))
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        let event = try XCTUnwrap(view.timeline.rows[10].events.first)
        view.selectEvent(event, channel: channels[10], double: false)
        XCTAssertEqual(monitor.guideSession.position?.channel, "id10")
        let reopened = GuideNativeTimeline(frame: frame)
        update(reopened, timeline: GuideTimeline(day: date, events: [], channels: []), navigation: target, ready: false)
        update(reopened, timeline: grid(date), navigation: target)
        XCTAssertEqual(reopened.offset.x, 1660, accuracy: 1)
        XCTAssertEqual(reopened.offset.y, 495, accuracy: 1)
        XCTAssertEqual(reopened.selectedID, event.id)
        let next = date.addingTimeInterval(86400)
        let jump = GuideNavigation(target: next, isToday: false)
        update(reopened, timeline: GuideTimeline(day: next, events: [], channels: []), navigation: jump, ready: false)
        update(reopened, timeline: grid(next, dropping: 3), navigation: jump)
        XCTAssertEqual(reopened.offset.y, 495 - 3 * 49, accuracy: 1)
        XCTAssertEqual(reopened.offset.x, 0, accuracy: 1)
    }

    func testTodaySurvivesRelaunchWithoutTicketsOrOtherAccounts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let day = Calendar.current.startOfDay(for: Date())
        let query = GuideQuery(day: day)
        let base = day.timeIntervalSince1970
        let one = Programme(eventId: 1, channelUuid: "a", start: base, stop: base + 600, title: "News",
                            image: "image?ticket=temporary", dvrUuid: "saved", dvrState: "recording")
        let two = Programme(eventId: 2, channelUuid: "b", start: base + 600, stop: base + 1800, title: "Sport")
        let initial = GuideDayArchive(directory: directory)
        _ = await initial.merge([one, two], query: query, scope: "server/user", language: .english, now: day)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let stored = try String(contentsOf: XCTUnwrap(files.first), encoding: .utf8)
        XCTAssertFalse(stored.contains("temporary"))
        XCTAssertFalse(stored.contains("server/user"))
        let reopened = GuideDayArchive(directory: directory)
        let time = day.addingTimeInterval(900)
        let past = await reopened.merge([], query: query, scope: "server/user", language: .english, now: time)
        XCTAssertEqual(past.map(\.id), [1])
        XCTAssertNil(past.first?.dvrUuid)
        let other = await reopened.merge([], query: query, scope: "server/other", language: .english, now: time)
        XCTAssertTrue(other.isEmpty)
        let german = await reopened.merge([], query: query, scope: "server/user", language: .german, now: time)
        XCTAssertTrue(german.isEmpty)
        let restricted = await reopened.merge([], query: GuideQuery(day: day, channel: "b"), scope: "server/user",
                                              language: .english, now: time)
        XCTAssertTrue(restricted.isEmpty)
        let nowOnly = await reopened.merge([], query: GuideQuery(day: day, nowOnly: true), scope: "server/user",
                                           language: .english, now: time)
        XCTAssertTrue(nowOnly.isEmpty)
        let next = day.addingTimeInterval(90000)
        let tomorrow = await reopened.merge([], query: GuideQuery(day: next), scope: "server/user", language: .english, now: next)
        XCTAssertTrue(tomorrow.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[0].path))
    }

    func testWeekIncludesCalendarDaysAcrossClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28)))
        let week = try XCTUnwrap(GlobalSearch.Period.week.interval(from: day, calendar: calendar))
        XCTAssertEqual(week.duration, 167 * 3600)
        let next = try XCTUnwrap(GlobalSearch.Period.tomorrow.interval(from: day, calendar: calendar))
        XCTAssertEqual(next.duration, 23 * 3600)
        let base = day.timeIntervalSince1970
        let overnight = Programme(eventId: 1, channelUuid: "c", start: base - 60, stop: base + 60)
        let last = Programme(eventId: 2, channelUuid: "c", start: base + 166 * 3600, stop: base + 168 * 3600)
        let outside = Programme(eventId: 3, channelUuid: "c", start: base + 167 * 3600, stop: base + 170 * 3600)
        let events = [last, overnight, outside].filter(GuideQuery(day: day, channel: "c", dayCount: 7).eventFilter(calendar: calendar))
        let sections = ScheduleDay.sections(events, starting: day, calendar: calendar)
        XCTAssertEqual(sections.map(\.id).first, day)
        XCTAssertEqual(sections.flatMap(\.events).map(\.id), [1, 2])
    }

    func testChannelWordsNarrowContentAndSymbolsRemainLiteral() {
        let words = GlobalSearch.Words(" WDR   Tatort ")
        XCTAssertTrue(words.matches(fields: ["Tatort"], channel: "WDR Köln", requireContent: true))
        XCTAssertFalse(words.matches(fields: ["Tatort"], channel: "BR", requireContent: true))
        XCTAssertFalse(words.matches(fields: ["Sport"], channel: "WDR Tatort", requireContent: true))
        XCTAssertFalse(GlobalSearch.Words("WDR").matches(fields: ["News"], channel: "WDR", requireContent: true))
        XCTAssertEqual(words.pattern(channels: ["WDR Köln", "BR"]), "Tatort")
        let names = ["Das Erste HD", "tagesschau24 HD", "ARD alpha HD"]
        XCTAssertEqual(GlobalSearch.Words("Tagesschau Das Erste HD").pattern(channels: names), "Tagesschau|Erste")
        XCTAssertEqual(GlobalSearch.Words("Erste HD").pattern(channels: names), "Erste|HD")
        XCTAssertEqual(GlobalSearch.Words("Das Erste HD Hafen").pattern(channels: names), "Hafen")
        XCTAssertEqual(GlobalSearch.Words("1+2").pattern(channels: []), #"1\+2"#)
    }

    func testCombinedSearchFindsTitleBeyondFirstSparsePage() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://search.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first { $0.name == "title" }?.value, "Tagesschau|Erste")
            let offset = Int(items?.first { $0.name == "start" }?.value ?? "") ?? 0
            let pageSize = GlobalSearch.limit + 1
            let entries: [[String: Any]] = (offset..<min(offset + pageSize, pageSize + 1)).map { index in
                ["eventId": index + 1, "start": 1_800_000_100 + index, "stop": 1_800_000_900 + index,
                 "title": index == pageSize ? "Tagesschau" : "Erste Hilfe",
                 "description": index == 0 ? "Aus der Tagesschau" : "",
                 "channelUuid": "c", "channelName": "Das Erste HD"]
            }
            return try JSONSerialization.data(withJSONObject: ["totalCount": pageSize + 1, "entries": entries])
        }
        let source = RecordingServerSource(id: "one", name: "", api: api)
        let hits = await GlobalSearch.programmes(in: [source], term: "Tagesschau Das Erste HD", language: .german, now: now,
            channels: ["one": ["c": "Das Erste HD", "t": "tagesschau24 HD"]])
        XCTAssertFalse(hits.failed)
        XCTAssertFalse(hits.hasMore)
        XCTAssertEqual(hits.hits.map(\.title), ["Erste Hilfe", "Tagesschau"])
    }

    func testProgrammePaginationContinuesOnlyOnUnfinishedServer() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://first.invalid", username: "", password: ""), configuration: config)
        let second = API(connection: .init(address: "http://second.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); second.close(); ManagementURLProtocol.response = nil }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let offset = items.first { $0.name == "start" }?.value
            let first = url.host == "first.invalid"
            if !first { XCTAssertEqual(offset, "0") }
            let id = offset == "0" ? 1 : 2
            let data: [String: Any] = ["totalCount": first ? 2 : 1, "entries": [
                ["eventId": id, "start": 1_800_000_100, "stop": 1_800_000_200, "title": "Tatort",
                 "channelUuid": "c", "channelName": "WDR"]
            ]]
            return try JSONSerialization.data(withJSONObject: data)
        }
        let sources = [RecordingServerSource(id: "one", name: "One", api: api),
                       RecordingServerSource(id: "two", name: "Two", api: second)]
        let first = await GlobalSearch.programmes(in: sources, term: "Tatort WDR", language: .german, now: now)
        XCTAssertEqual(first.next, ["one": 1])
        XCTAssertEqual(first.hits.count, 2)
        let all = await GlobalSearch.programmes(in: sources, term: "Tatort WDR", language: .german, now: now, continuing: first)
        XCTAssertFalse(all.hasMore)
        XCTAssertEqual(all.hits.count, 3)
        let item = SavedRecording(uuid: "saved", disp_title: "Tatort", broadcast: 1, filesize: 4000)
        let recorded = await GlobalSearch.recordedIDs(programmes: all.hits, recordings: [.init(source: sources[0], value: .recording(item))])
        XCTAssertEqual(recorded.map(\.server), ["one"])
    }

    func testPlannedEpisodeOpensSameSeriesAsLibraryWithFolderPrefixes() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://series.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let source = RecordingServerSource(id: "local", name: "", api: api)
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            let entries: [[String: Any]]
            switch url.path {
            case "/api/dvr/config/grid":
                entries = [["uuid": "root", "storage": "/Shows"]]
            case "/api/dvr/entry/grid":
                entries = [
                    ["uuid": "a", "disp_title": "Nordlicht", "disp_subtitle": "Hafen", "filesize": 100, "start": 10],
                    ["uuid": "b", "disp_title": "Nordlicht: Ebbe", "filename": "/Shows/Nordlicht/b.ts", "filesize": 100, "start": 20],
                    ["uuid": "c", "disp_title": "Nordlicht Spezial", "filesize": 100]
                ]
            case "/api/dvr/entry/grid_upcoming":
                entries = [["uuid": "timer", "disp_title": "Nordlicht: Flut", "sched_status": "scheduled"]]
            case "/api/epg/events/grid":
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(query?.first { $0.name == "title" }?.value, "Nordlicht")
                entries = []
            case "/api/dvr/autorec/grid":
                entries = [["uuid": "rule", "title": "Nordlicht"]]
            default:
                XCTFail("Unexpected request")
                entries = []
            }
            return try JSONSerialization.data(withJSONObject: ["entries": entries, "total": entries.count])
        }
        let result = await SeriesOverview.load(title: "Nordlicht: Flut", episodes: nil, source: source, language: .german)
        XCTAssertFalse(result.partial)
        XCTAssertEqual(result.title, "Nordlicht")
        XCTAssertEqual(result.episodes.map(\.id), ["a", "b"])
        XCTAssertEqual(result.planned.map(\.id), ["timer"])
        XCTAssertEqual(result.rules.map(\.id), ["rule"])
    }

    func testSeriesGapsUpcomingTimersDuplicatesAndResume() {
        let first = SavedRecording(uuid: "1", disp_title: "Nordlicht", autorec: "rule1", episode_disp: "S1E1")
        let copy = SavedRecording(uuid: "copy", disp_title: "Nordlicht", episode_disp: "S1E1")
        let last = SavedRecording(uuid: "3", disp_title: "Nordlicht", episode_disp: "S1E3")
        let planned = SavedRecording(uuid: "2", disp_title: "Nordlicht", broadcast: 5, episode_disp: "S1E2")
        let scheduled = Programme(eventId: 5, channelUuid: "a", start: 100, stop: 200, title: "Nordlicht")
        let next = Programme(eventId: 6, channelUuid: "a", start: 200, stop: 300, title: "Nordlicht: Hafen", seasonNumber: 2)
        let other = Programme(eventId: 7, channelUuid: "a", start: 300, stop: 400, title: "Nordlicht Spezial")
        let data = SeriesOverview(title: "Nordlicht", episodes: [first, copy, last], planned: [planned],
                                  airings: [scheduled, next, other], rules: [.init(uuid: "rule1"), .init(uuid: "other")])
        XCTAssertEqual(data.seasons, [1, 2])
        XCTAssertEqual(data.airings.map(\.id), [6])
        XCTAssertEqual(data.planned.map(\.id), ["2"])
        XCTAssertEqual(data.rules.map(\.id), ["rule1"])
        XCTAssertEqual(data.next(in: 1, seen: { $0.id == "1" }, available: { _ in true })?.id, "3")
        XCTAssertEqual(data.missing(in: nil), [RecordingEpisodeNumber("S1E2")!])
        XCTAssertEqual(data.missing(in: 2), [])
        let noSeasons = SeriesOverview(title: "X", episodes: [.init(uuid: "x", episode_disp: "E6")])
        XCTAssertTrue(noSeasons.missing(in: nil).isEmpty)
    }

    func testSearchTitleTimeAndRelevanceSortWithinCategory() {
        func hit(_ id: Int, title: String, start: TimeInterval) -> GlobalSearchHit {
            let item = Programme(eventId: id, channelUuid: "a", start: start, stop: start + 60, title: title)
            return GlobalSearchHit(source: nil, value: .programme(item))
        }
        let items = [hit(1, title: "Zug", start: 200), hit(2, title: "Ein Zug", start: 300), hit(3, title: "Reise", start: 100)]
        XCTAssertEqual(GlobalSearch.sorted(items, order: .relevance, term: "zug").map(\.title), ["Zug", "Ein Zug", "Reise"])
        XCTAssertEqual(GlobalSearch.sorted(items, order: .time, term: "zug").map(\.title), ["Reise", "Zug", "Ein Zug"])
        XCTAssertEqual(GlobalSearch.sorted(items, order: .title, term: "zug").map(\.title), ["Ein Zug", "Reise", "Zug"])
    }

    func testSearchDetectsScheduledAndRunningRecordingsWithoutGuideFlags() {
        let scheduled = SavedRecording(uuid: "timer", channel: "a", start: 200, stop: 300, sched_status: "scheduled")
        let running = SavedRecording(uuid: "live", channel: "b", broadcast: 9, sched_status: "recording")
        let finished = SavedRecording(uuid: "other", channel: "c", broadcast: 9, sched_status: "completed")
        let timers = GuideRecordingIndex(recordings: [scheduled, running, finished])
        func event(_ channel: String) -> Programme { Programme(eventId: 9, channelUuid: channel, start: 200, stop: 300) }
        XCTAssertEqual(timers.status(for: event("a")), .scheduled)
        XCTAssertEqual(timers.status(for: event("b")), .recording)
        XCTAssertNil(timers.status(for: event("c")))
    }

    func testScheduleAndTimelineShareOldEventsWithoutCachingFutureDays() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let day = Calendar.current.startOfDay(for: Date())
        let now = day.addingTimeInterval(1800)
        let base = day.timeIntervalSince1970
        let first = Programme(eventId: 1, channelUuid: "a", start: base, stop: base + 900)
        let other = Programme(eventId: 2, channelUuid: "b", start: base, stop: base + 900)
        let later = Programme(eventId: 3, channelUuid: "a", start: base + 100000, stop: base + 101000)
        let archive = GuideDayArchive(directory: directory)
        let query = GuideQuery(day: day)
        _ = await archive.merge([first, other], query: query, scope: "a", language: .german, now: day)
        let week = await archive.merge([later], query: GuideQuery(day: day, channel: "a", dayCount: 7),
                                       scope: "a", language: .german, now: now)
        XCTAssertEqual(week.map(\.id), [1, 3])
        let daily = await archive.merge([], query: query, scope: "a", language: .german, now: now)
        XCTAssertEqual(Set(daily.map(\.id)), [1, 2])
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let stored = try JSONDecoder().decode([Programme].self, from: Data(contentsOf: url))
        XCTAssertEqual(Set(stored.map(\.id)), [1, 2])
    }

    func testListModesAndSmallWindowThresholds() {
        XCTAssertTrue(BrowserListStyle.automatic.compact(width: 300, height: 800))
        XCTAssertTrue(BrowserListStyle.automatic.compact(width: 520, height: 280))
        XCTAssertFalse(BrowserListStyle.automatic.compact(width: 520, height: 600))
        XCTAssertTrue(BrowserListStyle.compact.compact(width: 1024, height: 768))
        XCTAssertFalse(BrowserListStyle.detailed.compact(width: 300, height: 280))
    }
}
