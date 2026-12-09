import XCTest
@testable import Tunerfenster

final class GuideAutoTimerTests: XCTestCase {
    let event = Programme(eventId: 20, channelUuid: "studio", start: 1_800, stop: 3_600,
                          title: "Meer (1+2)", subtitle: "Die Küste", serieslinkUri: "crid://serie/meer")

    func testMatchesEveryApplicableRuleIncludingInactiveRules() throws {
        let data = Data(#"""
        [
          {"uuid":"a","title":"^MEER \\(1\\+2\\)$","channel":"studio","enabled":false,"weekdays":[1,2,3,4,5,6,7],"start":"Any","start_window":"Any"},
          {"uuid":"b","title":"^Meer","tag":"natur"},
          {"uuid":"c","title":"Meer","channel":"anderer-sender"},
          {"uuid":"d","title":"Meer","tag":"sport"},
          {"uuid":"e","serieslink":"crid://serie/meer","title":"Alter Titel"},
          {"uuid":"f","serieslink":"crid://serie/sport","title":"Meer"},
          {"uuid":"g","title":"Küste","fulltext":true},
          {"uuid":"h","title":"Küste"},
          {"uuid":"i","title":"["},
          {"uuid":"j","title":""}
        ]
        """#.utf8)
        let rules = try JSONDecoder().decode([AutoRecordingRule].self, from: data)
        XCTAssertEqual(rules.filter { $0.covers(event, channelTags: ["natur"], linkedIDs: []) }.map(\.id), ["a","b","e","g"])
    }

    func testAdditionalRestrictionsRequireMatchingMetadataOrAnExplicitRecordingLink() {
        let rules = [AutoRecordingRule(uuid: "rating", title: "Meer", star_rating: 3),
                     .init(uuid: "duration", title: "Meer", minduration: 2_000),
                     .init(uuid: "genre", title: "Meer", content_type: 0x10),
                     .init(uuid: "repeat", title: "Meer", btype: 2),
                     .init(uuid: "category", title: "Meer", cat1: "Natur"),
                     .init(uuid: "linked", title: "Anderer Titel")]
        XCTAssertTrue(rules.allSatisfy { !$0.covers(event, channelTags: [], linkedIDs: []) })
        XCTAssertEqual(rules.filter { $0.covers(event, channelTags: [], linkedIDs: ["linked"]) }.map(\.id), ["linked"])
        var film = event
        film.starRating = 4
        film.genre = [0x11]
        film.repeat = 1
        film.category = ["Natur"]
        XCTAssertEqual(rules.filter { $0.covers(film, channelTags: [], linkedIDs: []) }.map(\.id), ["rating","genre","repeat","category"])
    }

    private func matches(_ rule: AutoRecordingRule, at timestamp: String, in zone: String = "Europe/Berlin") throws -> Bool {
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp)).timeIntervalSince1970
        let event = Programme(eventId: 23, channelUuid: "studio", start: start, stop: start + 1_800, title: "Meer")
        return try rule.covers(event, channelTags: [], linkedIDs: [], timeZone: XCTUnwrap(TimeZone(identifier: zone)))
    }

    func testWeekdayAndMidnightWindowUseDayOfBroadcastStartOnItsOwnServer() throws {
        let monday = AutoRecordingRule(uuid: "monday", title: "Meer", weekdays: [1], start: "23:00", start_window: "01:00")
        // Sunday in UTC, Monday in Berlin. The after-midnight half uses Monday's rule.
        XCTAssertTrue(try matches(monday, at: "2026-11-29T23:00:00Z"))
        XCTAssertFalse(try matches(monday, at: "2026-11-29T23:00:00Z", in: "UTC"))
        XCTAssertTrue(try matches(monday, at: "2026-11-30T00:00:59Z"))
        XCTAssertFalse(try matches(monday, at: "2026-11-30T00:01:00Z"))
        XCTAssertTrue(try matches(monday, at: "2026-11-30T22:00:00Z"))
        XCTAssertFalse(try matches(monday, at: "2026-11-30T23:00:00Z"))
    }

    func testInclusiveWindowsDSTAndUnrestrictedBounds() throws {
        var rule = AutoRecordingRule(uuid: "sunday", title: "Meer", weekdays: [7], start: "02:15", start_window: "02:45")
        // Both occurrences of 02:30 on the autumn clock change.
        XCTAssertTrue(try matches(rule, at: "2026-10-25T00:30:00Z"))
        XCTAssertTrue(try matches(rule, at: "2026-10-25T01:30:00Z"))
        XCTAssertFalse(try matches(rule, at: "2026-10-25T01:46:00Z"))
        XCTAssertTrue(try matches(rule, at: "2026-10-25T00:15:00Z"))
        XCTAssertTrue(try matches(rule, at: "2026-10-25T01:45:59Z"))
        rule.start_window = "02:15"
        XCTAssertTrue(try matches(rule, at: "2026-10-25T01:15:59Z"))
        XCTAssertFalse(try matches(rule, at: "2026-10-25T01:16:00Z"))
        rule.start_window = "Any"
        XCTAssertTrue(try matches(rule, at: "2026-10-25T13:30:00Z"))
        rule.weekdays = []
        XCTAssertFalse(try matches(rule, at: "2026-10-25T13:30:00Z"))
        rule.weekdays = nil
        XCTAssertTrue(try matches(rule, at: "2026-10-26T13:30:00Z"))
    }

    func testScheduleEditsPreserveServerDefaultsAndValidateSelectedBounds() throws {
        let legacy = AutoRecordingRule(uuid: "rule")
        let defaults = AutoRecordingRuleEdits(weekdays: Set(1...7), timeWindow: .anyTime)
        var node = [String: Any]()
        try defaults.pending(on: legacy).writeSchedule(to: &node)
        XCTAssertTrue(node.isEmpty)
        let invalid: [AutoRecordingRuleEdits] = [.init(weekdays: []), .init(weekdays: [0, 1]),
                                                 .init(timeWindow: .between(start: -1, end: 60)),
                                                 .init(timeWindow: .between(start: 0, end: 1440))]
        for edit in invalid { XCTAssertThrowsError(try edit.writeSchedule(to: &node)) }
    }

    func testRecordingOptionsUseServerChoicesAndLeaveLegacyValuesUntouched() throws {
        let data = Data(#"""
        {"props":[{"id":"config_name","default":"","enum":{"type":"api"}},
                  {"id":"record","default":15,"enum":[{"key":15,"val":"Profile"},{"key":16,"val":"Future mode"}]},
                  {"id":"start_extra","enum":[{"key":120,"val":"120 min"},{"key":120,"val":"2 hr"}]},
                  {"id":"fulltext","default":false},{"id":"btype","rdonly":true}]}
        """#.utf8)
        let schema = try JSONDecoder().decode(AutoTimerSchema.self, from: data)
        XCTAssertEqual(schema["record"]?.defaultValue, 15)
        XCTAssertEqual(schema["record"]?.choices.last?.val, "Future mode")
        XCTAssertEqual(schema["start_extra"]?.choices.map(\.key), [120])
        XCTAssertNotNil(schema["fulltext"])
        XCTAssertNil(schema["stop_extra"])
        XCTAssertNil(schema["btype"])
        let rule = AutoRecordingRule(uuid: "saved", btype: 44, record: 37, config_name: "removed")
        var node = [String: Any]()
        try AutoRecordingRuleEdits(duplicateMode: 37, postRoll: 8).pending(on: rule).writeSchedule(to: &node)
        XCTAssertEqual(node as? [String: Int], ["stop_extra": 8])
    }

    func testDraftPreviewTracksFullTextAndBroadcastTypeIndependentlyOfDVRSettings() {
        let saved = AutoRecordingRule(uuid: "rule", title: "Küste")
        var repeatEvent = event
        repeatEvent.repeat = 1
        let edits = AutoRecordingRuleEdits(duplicateMode: 8, profileID: "archive", postRoll: 30, broadcastType: 2, fullText: true)
        let draft = edits.previewRule(basedOn: saved)
        XCTAssertTrue(AutoTimerPreviewSearch(rule: draft, language: .german).fullText)
        XCTAssertTrue(draft.covers(repeatEvent, channelTags: [], linkedIDs: []))
        XCTAssertFalse(draft.covers(event, channelTags: [], linkedIDs: []))
        XCTAssertFalse(saved.covers(repeatEvent, channelTags: [], linkedIDs: []))
    }

    func testPlannedRecordingLinksOnlyToItsOwnServersAutoTimer() throws {
        let uuid = String(repeating: "a", count: 32)
        let data = Data(#"[{"uuid":"generated","autorec":"\#(uuid)"},{"uuid":"manual"},{"uuid":"time","autorec":"","timerec":"\#(uuid)"},{"uuid":"broken","autorec":"?"}]"#.utf8)
        let recordings = try JSONDecoder().decode([SavedRecording].self, from: data)
        XCTAssertEqual(recordings[0].autoTimerID(on: "server-a"), .init(serverID: "server-a", itemID: uuid))
        XCTAssertNotEqual(recordings[0].autoTimerID(on: "server-a"), recordings[0].autoTimerID(on: "server-b"))
        XCTAssertTrue(recordings.dropFirst().allSatisfy { $0.autoTimerID(on: "server-a") == nil })
    }

    func testUnsavedPreviewUsesServerWeekdayAndTimeWithoutKeepingOldScheduledMatches() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let sunday = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-29T23:30:00Z"))
        let start = sunday.timeIntervalSince1970
        func programme(_ id: Int, _ offset: Double, _ channel: String = "studio", title: String = "Meer (1+2)") -> Programme {
            .init(eventId: id, channelUuid: channel, start: start + offset, stop: start + offset + 1800,
                  title: title, dvrUuid: "already-scheduled")
        }
        let events = [programme(1, 0), programme(2, 3600), programme(3, 86_400),
                      programme(4, 0, "other"), programme(5, 0, title: "Meer 112")]
        let channels: [Channel] = [.init(uuid: "studio", name: "Studio", tags: ["nature"]), .init(uuid: "other", name: "Other")]
        let baseline = AutoRecordingRuleEdits(title: " Meer (1+2) ", tag: "nature").previewRule(basedOn: nil)
        let draft = AutoRecordingRuleEdits(weekdays: [1], timeWindow: .between(start: 23 * 60, end: 60)).previewRule(basedOn: baseline)
        XCTAssertEqual(AutoTimerPreviewSearch(rule: baseline, language: .german), AutoTimerPreviewSearch(rule: draft, language: .german))
        let filter = AutoTimerPreviewFilter(rule: draft, channels: channels, timeZone: zone)
        let matches = try await filter.matches(in: events, now: sunday)
        XCTAssertEqual(matches.map(\.id), [1])
        let tomorrow = AutoRecordingRuleEdits(weekdays: [2], timeWindow: .anyTime).previewRule(basedOn: draft)
        let changed = try await AutoTimerPreviewFilter(rule: tomorrow, channels: channels, timeZone: zone).matches(in: events, now: sunday)
        XCTAssertEqual(changed.map(\.id), [3])
        XCTAssertNil(baseline.weekdays)
        XCTAssertNil(baseline.start)
    }

    func testPreviewPreservesSeriesAndOtherServerFiltersWhenEditingTitle() async throws {
        let saved = AutoRecordingRule(uuid: "saved", title: "Originally", channel: "studio", serieslink: "crid://serie/meer", minduration: 1200)
        let draft = AutoRecordingRuleEdits(title: "^Episode [0-9]+$").previewRule(basedOn: saved)
        XCTAssertEqual(draft.title, "^Episode [0-9]+$")
        XCTAssertTrue(AutoTimerPreviewSearch(rule: draft, language: .english).title.isEmpty)
        let short = Programme(eventId: 2, channelUuid: "studio", start: 90, stop: 110, title: "Episode 2", serieslinkUri: saved.serieslink)
        let matches = try await AutoTimerPreviewFilter(rule: draft, channels: [], timeZone: .gmt)
            .matches(in: [event, short], now: Date(timeIntervalSince1970: 50))
        XCTAssertEqual(matches.map(\.id), [event.id])
    }

    func testDVRLinksStayWithTheirBroadcastAndChannelAndIgnoreManualTimers() {
        var selected = event
        selected.dvrUuid = "saved"
        let entries: [RecordingEntry] = [
            .init(uuid: "a", channel: "studio", broadcast: 20, sched_status: "scheduled", autorec: "first"),
            .init(uuid: "b", channel: "studio", broadcast: nil, sched_status: "recording", start: 1800, stop: 3600, autorec: "second"),
            .init(uuid: "saved", channel: "studio", broadcast: 0, sched_status: "scheduled", autorec: "third"),
            .init(uuid: "other", channel: "elsewhere", broadcast: 20, sched_status: "scheduled", autorec: "wrong-channel"),
            .init(uuid: "later", channel: "studio", broadcast: 22, sched_status: "scheduled", start: 1800, stop: 3600, autorec: "wrong-event"),
            .init(uuid: "manual", channel: "studio", broadcast: 20, sched_status: "scheduled")]
        XCTAssertEqual(GuideRecordingIndex(entries: entries).autoTimerIDs(for: selected), ["first","second","third"])
    }
}
