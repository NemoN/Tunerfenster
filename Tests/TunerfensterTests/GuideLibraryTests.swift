import AppKit
import XCTest
@testable import Tunerfenster

final class GuideLibraryTests: XCTestCase {
    private func recording(_ id: String, subtitle: String? = nil, episode: String? = nil) -> SavedRecording {
        SavedRecording(uuid: id, disp_title: "Nordlicht", disp_subtitle: subtitle, start: 100, filesize: 500,
                       episode_disp: episode, sched_status: "completed")
    }

    private func programme(title: String = "Nordlicht", subtitle: String? = nil) -> Programme {
        Programme(eventId: 321, channelUuid: "station", start: 2000, stop: 3600, title: title, subtitle: subtitle)
    }

    func testOneRecordingAppearsWithoutWarningForTitleAlone() throws {
        var item = recording("a")
        item.playposition = 117
        let index = GuideLibrary(recordings: [item])
        let event = programme(title: "  NORDLICHT  ")
        let only = try XCTUnwrap(index.matches(event).first)
        XCTAssertFalse(only.possibleDuplicate)
        XCTAssertEqual(only.item.progress.position, 117)
        XCTAssertTrue(index.matches(programme(title: "Nordlicht Extra")).isEmpty)
    }

    func testNumberedMatchComesFirstAndConflictingSeasonOrEpisodeRulesOutSubtitle() throws {
        let event = try JSONDecoder().decode(Programme.self, from: Data(#"""
        {"eventId":1,"channelUuid":"station","start":2000,"stop":3600,"title":"Nordlicht",
         "subtitle":"Die Insel","seasonNumber":1,"episodeNumber":2}
        """#.utf8))
        let index = GuideLibrary(recordings: [
            recording("wrong-season", subtitle: "Die Insel", episode: "S02E02"),
            recording("wrong-episode", subtitle: "Die Insel", episode: "S01E03"),
            recording("match", episode: "S01E02")
        ])
        let matches = index.matches(event)
        XCTAssertEqual(matches.map(\.id), ["match", "wrong-season", "wrong-episode"])
        XCTAssertEqual(matches.filter(\.possibleDuplicate).map(\.id), ["match"])
    }

    func testEpisodeTitleAndExplicitSeriesOrParentFolderMatch() {
        var folder = recording("folder")
        folder.disp_title = "Nordlicht: Der Hafen"
        folder.directory = "/Shows/Nordlicht"
        var explicit = recording("metadata")
        explicit.disp_title = "Der Sturm"
        explicit.disp_description = "Serie: Nordlicht"
        let index = GuideLibrary(recordings: [folder, explicit, recording("subtitle", subtitle: "Heimkehr")])
        for (subtitle, id) in [("DER    HAFEN", "folder"), ("Der Sturm", "metadata"), ("Heimkehr", "subtitle")] {
            let matches = index.matches(programme(subtitle: subtitle))
            XCTAssertEqual(matches.count, 3)
            XCTAssertEqual(matches.filter(\.possibleDuplicate).map(\.id), [id])
        }
    }

    func testCombinedProgrammeTitleRecognizesKnownSeriesButPrefersExactMatch() {
        let first = recording("first", subtitle: "Die Insel")
        let index = GuideLibrary(recordings: [first])
        for title in ["Nordlicht: Die Insel", "Nordlicht – Die Insel", "Nordlicht - Die Insel"] {
            XCTAssertEqual(index.matches(programme(title: title)).first?.possibleDuplicate, true)
        }
        XCTAssertTrue(index.matches(programme(title: "Nordlicht-Spezial")).isEmpty)
        var special = recording("special")
        special.disp_title = "Nordlicht: Die Insel"
        let exact = GuideLibrary(recordings: [first, special])
        XCTAssertEqual(exact.matches(programme(title: "Nordlicht: Die Insel")).map(\.id), ["special"])
    }

    func testExcludesTimersLiveAndMissingFilesAndDeduplicatesDownloads() {
        var future = recording("future")
        future.filesize = nil
        future.sched_status = "scheduled"
        var live = recording("live")
        live.sched_status = "recording"
        var missing = recording("missing")
        missing.filesize = 0
        var unrelated = recording("unmatched")
        unrelated.offlineSeriesScope = "other"
        var copy = recording("a")
        copy.offlineRecordingID = "a"
        let index = GuideLibrary(recordings: [future, live, missing, recording("a")],
                                 downloads: [copy, unrelated, recording("local")])
        let matches = index.matches(programme())
        XCTAssertEqual(Set(matches.map(\.id)), ["a", "local"])
        XCTAssertEqual(matches.count, 2)
        XCTAssertNil(matches.first { $0.id == "a" }?.item.offlineRecordingID)
    }

    func testExactRecordingLinkSurvivesRenamingButCannotCrossChannels() {
        var item = recording("linked")
        item.channel = "station"
        let index = GuideLibrary(recordings: [item])
        var event = programme(title: "New title")
        event.dvrUuid = item.id
        XCTAssertEqual(index.matches(event).first?.possibleDuplicate, true)
        item.channel = "other"
        XCTAssertTrue(GuideLibrary(recordings: [item]).matches(event).isEmpty)
    }

    @MainActor func testCompactRowsAndSpacePreviewUseTheSelectedEventWithoutPlaying() throws {
        _ = NSApplication.shared
        let now = Date(), start = now.timeIntervalSince1970 - 20
        let channels = [Channel(uuid: "a", name: "One", number: 1234), Channel(uuid: "b", name: "Two", number: 2345)]
        let events = channels.enumerated().map { index, channel in
            Programme(eventId: index + 10, channelUuid: channel.uuid, start: start, stop: start + 3600, title: channel.name)
        }
        let guide = GuideTimeline(day: now, events: events, channels: channels, now: now)
        let native = GuideNativeTimeline(frame: NSRect(x: 0, y: 0, width: 480, height: 300))
        let monitor = Monitor()
        var previewed = [Int]()
        let navigation = GuideNavigation(target: now, isToday: true)
        func update(_ compact: Bool, selected: Int?) {
            native.update(timeline: guide, monitor: monitor, selectedID: selected, dataReady: true,
                          navigation: navigation, hasLiveStream: false, recordingIndex: nil,
                          clockFormat: .twentyFourHour, language: .german, select: { _ in XCTFail() },
                          playChannel: { _ in XCTFail() }, compactRows: compact, preview: { previewed.append($0.id) })
        }
        update(false, selected: nil)
        XCTAssertFalse(native.previewSelection())
        let regular = native.contentHeight
        update(true, selected: 11)
        XCTAssertLessThan(native.contentHeight, regular)
        XCTAssertFalse(native.logoRect.intersects(native.numberRect))
        XCTAssertLessThanOrEqual(native.numberRect.maxY, native.rowHeight)
        let rect = try XCTUnwrap(native.eventRect(events[1], row: 1))
        XCTAssertEqual(native.event(at: NSPoint(x: rect.midX, y: rect.midY))?.0.id, 11)
        XCTAssertEqual(native.visibleRows(in: rect), 1..<2)
        let canvas = try XCTUnwrap(native.subviews.compactMap { $0 as? NSScrollView }.first?.documentView)
        let space = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        canvas.keyDown(with: space)
        XCTAssertEqual(previewed, [11])
        update(false, selected: 11)
        XCTAssertEqual(native.contentHeight, regular)
        XCTAssertEqual(native.selectedID, 11)
    }
}
