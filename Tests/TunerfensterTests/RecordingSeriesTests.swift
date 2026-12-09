import XCTest
@testable import Tunerfenster

final class RecordingSeriesTests: XCTestCase {
    private func episode(_ id: String, _ date: Double, _ number: String?, _ title: String = "Nordlicht") -> SavedRecording {
        .init(uuid: id, disp_title: title, start: date, filesize: 500, autorec: "shared-rule", episode_disp: number, sched_status: "completed")
    }

    func testSeriesAcrossFoldersAndBroadRulesAndMissingMetadata() throws {
        var a = episode("a", 30, "Staffel 1.Folge 2")
        a.directory = "/Shows/Friday"
        var b = episode("b", 50, "Season 1/4.Episode 1/12", "Die Rückkehr")
        b.disp_description = "Serie: Nordlicht"
        b.directory = "/Archive/Saturday"
        var c = episode("c", 40, nil, "NORDLICHT")
        c.offlineSeriesScope = "former-server"
        let other = episode("d", 20, "S01E01", "Lindenwald")
        let unknown = [SavedRecording(uuid: "unknown"), SavedRecording(uuid: "unknown-2")]
        let items = [a, b, c, other] + unknown
        let index = RecordingSeriesIndex(items)
        let groups = index.visibleGroups(for: items)
        XCTAssertEqual(groups.map { $0.episodes.map(\.id) }, [["b","a"]])
        let filtered = index.visibleGroups(for: [a, other])
        XCTAssertEqual(filtered.map(\.title), ["Nordlicht"])
        XCTAssertEqual(filtered.map { $0.episodes.map(\.id) }, [["a"]])
    }

    func testEpisodeOrderAndNextPlayableUnwatchedEpisode() {
        let first = episode("first", 90, "S01E01")
        let repeatFirst = episode("repeat", 100, "1x01")
        var second = episode("second", 70, "Staffel 1. Folge 2")
        second.playcount = 1
        let repeatSecond = episode("repeat-second", 60, "Season 1.Episode 2")
        var missing = episode("missing", 50, "S01E03")
        missing.filesize = 0
        var live = episode("live", 40, "S01E04")
        live.sched_status = "recording"
        let next = episode("next", 20, "Season 2.Episode 1")
        let index = RecordingSeriesIndex([first, repeatFirst, second, repeatSecond, missing, live, next])
        XCTAssertEqual(index.next(after: first.id, seen: { $0.progress.seen }, available: { $0.canPlay })?.id, next.id)
        XCTAssertEqual(index.next(after: first.id, seen: { $0.progress.seen }, available: { $0.canPlay || $0.id == missing.id })?.id, missing.id)
        XCTAssertNil(index.next(after: next.id, seen: { _ in false }, available: { _ in true }))
    }

    func testSeriesUsesMatchingFolderPrefixWhenEpisodeHasNoSeriesMetadata() {
        let legacy = SavedRecording(uuid: "legacy", disp_title: "Tatort: Donuts", start: 10, directory: "Archiv/Tatort")
        let current = SavedRecording(uuid: "current", disp_title: "Tatort", disp_subtitle: "Vier Leben", start: 20, directory: "Tatort")
        let other = SavedRecording(uuid: "other", disp_title: "Tatort: Kinofilm", start: 30, directory: "Filme")
        let items = [legacy, current, other]
        let catalogue = RecordingListCatalogue(items: items, storageRoots: [], sort: .dateNewest)
        let groups = catalogue.series.visibleGroups(for: items)
        XCTAssertEqual(groups.map(\.title), ["Tatort"])
        XCTAssertEqual(groups.map { $0.episodes.map(\.id) }, [["legacy", "current"]])
        XCTAssertEqual(catalogue.rows[legacy.id]?.episodeTitle, "Donuts")
    }

    func testUnnumberedEpisodesKeepTheirChronologicalSlots() {
        let items = [episode("e2", 10, "S2E2"), episode("unknown", 20, nil), episode("e1", 30, "S2E1")]
        XCTAssertEqual(RecordingSeriesIndex(items).visibleGroups(for: items)[0].episodes.map(\.id), ["e1","unknown","e2"])
        XCTAssertNil(RecordingEpisodeNumber("Teil einer Doku 1984"))
        XCTAssertNil(RecordingEpisodeNumber("S01E00"))
        XCTAssertNotNil(RecordingEpisodeNumber("Episode 3/7"))
    }

    func testContinueWatchingAndLocalFiltersComposeWithSearchAndPendingProgress() {
        var a = episode("a", 20, nil), b = episode("b", 10, nil)
        a.playposition = 20; a.playcount = 1; b.playposition = 5
        var c = episode("c", 30, nil); c.filesize = 0; c.playposition = 12
        let snapshot = RecordingListSnapshot(items: [a,b,c], storageRoots: [], sort: .dateNewest, term: "Nordlicht")
        let filters = RecordingFilters(watch: .started, onMac: true)
        let results = filters.results(in: snapshot, local: { $0.id != "b" }, progress: { $0.progress })
        XCTAssertEqual(results.map(\.id), ["c"])
        let pending = filters.results(in: snapshot, local: { _ in true }, progress: { _ in .init(playposition: 0, playcount: 1) })
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(RecordingFilters(watch: .started).results(in: snapshot, local: { _ in false }, progress: { $0.progress }).map(\.id), ["b"])
    }
}
