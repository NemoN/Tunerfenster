import AppKit
import XCTest
@testable import Tunerfenster

/// Opt in with the same local configuration used by MonitorTests. No writes to TVHeadend.
final class LiveBrowserTests: XCTestCase {
    private func liveAPI() throws -> API {
        guard let path = ProcessInfo.processInfo.environment["TVH_INTEGRATION_ENV"] else {
            throw XCTSkip("Set TVH_INTEGRATION_ENV to run the read-only browser tests")
        }
        let api = API(connection: .fromEnvironment(try String(contentsOfFile: path, encoding: .utf8)))
        api.serverID = "live"
        return api
    }

    @MainActor
    func testLiveWeekAndDayArchive() async throws {
        let api = try liveAPI()
        defer { api.close() }
        let now = Date()
        let current = try await api.guideEvents(query: GuideQuery(day: now, nowOnly: true), language: .german)
        let active = Programme.currentByChannel(current, at: now)
        let channel = try XCTUnwrap(active.values.first { $0.channelName == "ZDF HD" } ?? active.values.first)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let query = GuideQuery(day: now, channel: channel.channelUuid, dayCount: 7)
        let model = ProgrammeGuideModel()
        await model.load(api: api, query: query, language: .german, archive: GuideDayArchive(directory: folder))
        XCTAssertNil(model.error)
        let events = model.events
        let days = ScheduleDay.sections(events, starting: now)
        print("TVHLIVE current=\(active.count) week=\(events.count) days=\(days.count) images=\(events.filter { !$0.imageReferences.isEmpty }.count)")
        XCTAssertTrue((1...7).contains(days.count))
        XCTAssertEqual(Set(events.map(\.id)).count, events.count)
        XCTAssertTrue(events.allSatisfy(query.eventFilter()))
        let first = try XCTUnwrap(events.first)
        let later = first.stopDate.addingTimeInterval(1)
        if Calendar.current.isDate(now, inSameDayAs: later) {
            let archive = GuideDayArchive(directory: folder)
            let scope = try XCTUnwrap(SelectionStore.scope(for: api.connection))
            let restored = await archive.merge([], query: GuideQuery(day: now, channel: channel.channelUuid),
                                               scope: api.serverID + "\n" + scope, language: .german, now: later)
            XCTAssertTrue(restored.contains { $0.id == first.id })
            XCTAssertTrue(restored.allSatisfy { $0.stopDate <= later && $0.imageReferences.isEmpty })
        }
        for event in events.filter({ !$0.imageReferences.isEmpty }).prefix(3) {
            if let image = await api.programmeImage(for: event.imageReferences) {
                print("TVHLIVE artwork=\(image.width)x\(image.height)")
                XCTAssertGreaterThan(image.height, 0)
                break
            }
        }
    }

    @MainActor
    func testLiveGuidePositionAfterBackgroundInterval() async throws {
        _ = NSApplication.shared
        let api = try liveAPI()
        defer { api.close() }
        let channels: [Channel] = try await api.all("channel/grid")
        let now = Date()
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        func grid(_ day: Date) async throws -> GuideTimeline {
            let query = GuideQuery(day: day)
            let events = try await api.guideEvents(query: query, language: .german)
            return GuideTimeline(day: day, events: events.filter(query.eventFilter()), channels: channels)
        }
        let future = try await grid(tomorrow)
        let monitor = Monitor()
        let session = monitor.guideSession
        session.day = tomorrow
        session.navigation = GuideNavigation(target: tomorrow, isToday: false)
        session.selectedID = try XCTUnwrap(future.rows.first?.events.first?.id)
        let view = GuideNativeTimeline(frame: NSRect(x: 0, y: 0, width: 775, height: 330))
        func display(_ timeline: GuideTimeline) {
            view.update(timeline: timeline, monitor: monitor, selectedID: session.selectedID, dataReady: true,
                        navigation: session.navigation, hasLiveStream: false, recordingIndex: nil, clockFormat: .twentyFourHour,
                        language: .german, now: now, select: { session.selectedID = $0 }, playChannel: { _ in XCTFail() })
            view.layout()
        }
        display(future)
        let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: NSPoint(x: 1100, y: 495))
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        let position = view.offset
        let channel = try XCTUnwrap(session.position?.channel)
        // Supply the elapsed interval without changing the Mac's clock.
        XCTAssertFalse(GuideSession.shouldRefresh(since: now.addingTimeInterval(-599), now: now))
        display(future)
        XCTAssertEqual(view.offset, position)
        XCTAssertNotNil(view.selectedID)
        XCTAssertTrue(GuideSession.shouldRefresh(since: now.addingTimeInterval(-600), now: now))
        session.returnToNow(now)
        let today = try await grid(now)
        display(today)
        view.tick(at: now)
        XCTAssertNil(view.selectedID)
        let target = try XCTUnwrap(GuideTimelineZoom.nowOffset(now: now, start: today.start, end: today.end,
            scale: view.pointsPerSecond, viewportWidth: view.viewport.width))
        XCTAssertEqual(view.offset.x, target, accuracy: 1)
        if let row = today.rows.firstIndex(where: { $0.id == channel }),
           CGFloat(row + 1) * view.rowHeight + view.viewport.height < view.contentHeight {
            XCTAssertEqual(session.position?.channel, channel)
        }
        print("TVHLIVE timeline today=\(today.rows.count) tomorrow=\(future.rows.count)")
    }

    func testLiveSearchPagesAndPeriods() async throws {
        let api = try liveAPI()
        defer { api.close() }
        let now = Date()
        let source = RecordingServerSource(id: api.serverID, name: "", api: api)
        let channels: [Channel] = try await api.all("channel/grid")
        let names = Dictionary(channels.map { ($0.uuid, $0.name) }, uniquingKeysWith: { first, _ in first })
        var knownEvent: Programme?
        for period in GlobalSearch.Period.allCases {
            let first = await GlobalSearch.programmes(in: [source], term: "Tagesschau", language: .german,
                                                       now: now, period: period, channels: [source.id: names])
            XCTAssertFalse(first.failed)
            let batch = first.hasMore ? await GlobalSearch.programmes(in: [source], term: "Tagesschau", language: .german,
                now: now, period: period, channels: [source.id: names], continuing: first) : first
            print("TVHLIVE \(period.rawValue) first=\(first.hits.count) totalLoaded=\(batch.hits.count) more=\(batch.hasMore)")
            XCTAssertFalse(batch.failed)
            XCTAssertEqual(Set(batch.hits.map(\.id)).count, batch.hits.count)
            XCTAssertTrue(Set(first.hits.map(\.id)).isSubset(of: Set(batch.hits.map(\.id))))
            if first.hasMore {
                XCTAssertTrue(!batch.hasMore || (batch.next[source.id] ?? 0) > (first.next[source.id] ?? 0))
            }
            for hit in batch.hits {
                guard case .programme(let event) = hit.value else { return XCTFail() }
                if period == .all, knownEvent == nil, event.title?.lowercased() == "tagesschau",
                   event.channelName?.isEmpty == false, event.startDate > now { knownEvent = event }
                XCTAssertGreaterThan(event.stopDate, now)
                if let range = period.interval(from: now) {
                    XCTAssertLessThan(event.startDate, range.end)
                    if period == .tomorrow { XCTAssertGreaterThanOrEqual(event.startDate, range.start) }
                }
            }
        }
        if let knownEvent, let name = knownEvent.channelName {
            let combined = await GlobalSearch.programmes(in: [source], term: "Tagesschau " + name,
                language: .german, now: now, channels: [source.id: names])
            print("TVHLIVE combined matches=\(combined.hits.count) more=\(combined.hasMore)")
            XCTAssertTrue(combined.hits.contains { $0.id.item == String(knownEvent.id) })
        }
        for term in ["Tagesschau WDR", "WDR", "heute ZDF"] {
            let hits = await GlobalSearch.programmes(in: [source], term: term, language: .german, now: now, channels: [source.id: names])
            print("TVHLIVE \(term) hits=\(hits.hits.count) more=\(hits.hasMore)")
            XCTAssertFalse(hits.failed)
            for hit in hits.hits {
                guard case .programme(let event) = hit.value else { return XCTFail() }
                let words = term.split(separator: " ").map(String.init)
                let content = [event.title, event.subtitle, event.summary, event.description].compactMap { $0 }.joined(separator: " ")
                XCTAssertTrue(words.contains { content.localizedStandardContains($0) })
                let combined = content + " " + (event.channelName ?? names[event.channelUuid] ?? "")
                XCTAssertTrue(words.allSatisfy { combined.localizedStandardContains($0) })
            }
        }
    }

    func testLiveSeriesAndLibrary() async throws {
        let api = try liveAPI()
        defer { api.close() }
        let source = RecordingServerSource(id: api.serverID, name: "", api: api)
        let items = try await api.savedRecordings().filter(\.isExisting)
        let roots = (try? await api.recordingStorageRoots()) ?? []
        let catalogue = RecordingListCatalogue(items: items, storageRoots: roots, sort: .dateOldest)
        let groups = catalogue.series.visibleGroups(for: items).sorted { $0.episodes.count > $1.episodes.count }
        let planned = try await api.plannedRecordings()
        let batch = await GlobalSearch.recordings(in: [source])
        XCTAssertFalse(batch.failed)
        XCTAssertEqual(batch.hits.count, items.filter(\.canPlay).count)
        print("TVHLIVE recordings=\(items.count) playable=\(batch.hits.count) series=\(groups.count) planned=\(planned.count)")
        for group in groups.prefix(3) {
            let overview = await SeriesOverview.load(title: group.title, episodes: group.episodes, source: source, language: .german)
            print("TVHLIVE episodes=\(overview.episodes.count) seasons=\(overview.seasons.count) airings=\(overview.airings.count) rules=\(overview.rules.count) partial=\(overview.partial)")
            let fromSchedule = await SeriesOverview.load(title: group.title, episodes: nil, source: source, language: .german)
            print("TVHLIVE fromSchedule=\(fromSchedule.episodes.count) library=\(group.episodes.count)")
            XCTAssertEqual(fromSchedule.episodes.count, group.episodes.count)
            XCTAssertTrue(Set(fromSchedule.episodes.map(\.id)) == Set(group.episodes.map(\.id)))
            XCTAssertFalse(fromSchedule.partial)
            XCTAssertFalse(overview.partial)
            XCTAssertEqual(overview.episodes.count, group.episodes.count)
            XCTAssertTrue(overview.next(in: nil, seen: { _ in true }, available: { _ in true }) == nil)
            XCTAssertEqual(Set(overview.airings.map(\.id)).count, overview.airings.count)
        }
        for item in items.filter({ !$0.imageReferences.isEmpty }).prefix(3) {
            if let image = await api.programmeImage(for: item.imageReferences) {
                print("TVHLIVE recordingArtwork=\(image.width)x\(image.height)")
                break
            }
        }
    }
}
