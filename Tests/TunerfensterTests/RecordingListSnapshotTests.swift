import XCTest
@testable import Tunerfenster

final class RecordingListSnapshotTests: XCTestCase {
    private let roots = [RecordingStorage(uuid: "root", storage: "/recordings")]
    private func item(_ id: String, _ title: String, _ path: String, date: Double = 100, duration: Double = 3600) -> SavedRecording {
        SavedRecording(uuid: id, disp_title: title, channelname: "Channel", start: date, duration: duration,
                       filesize: 100, sched_status: "completed", filename: "/recordings/\(path)/\(id).ts")
    }

    func testPreparedRowsPreserveFullTitlesForSearchAndShortenOnlyVisibleFolderPrefixes() throws {
        let items = [item("one", "Tatort: Charlie", "Tatort"), item("two", "Tatort: Donuts", "Tatort"),
                     item("single", "News: Today", "News")]
        let snapshot = RecordingListSnapshot(items: items, storageRoots: roots, sort: .nameAscending, term: "")
        let row = try XCTUnwrap(snapshot.rows["one"])
        XCTAssertEqual(row.fullName, "Tatort: Charlie")
        XCTAssertEqual(row.folderTitle, "Charlie")
        XCTAssertTrue(row.description.contains("Tatort: Charlie"))
        XCTAssertTrue(row.playLabel.contains("Tatort: Charlie"))
        XCTAssertEqual(snapshot.rows["single"]?.folderTitle, "News: Today")
        XCTAssertEqual(snapshot.rootEntries.map(\.name), ["News: Today", "Tatort"])
        let folder = try XCTUnwrap(snapshot.tree.folders.first)
        XCTAssertEqual(snapshot.folderEntries[folder.id]?.map(\.id), ["recording/one", "recording/two"])
        for term in ["Charlie", "Channel", "Tatort"] {
            let searched = RecordingListSnapshot(items: items, storageRoots: roots, sort: .nameAscending, term: term)
            XCTAssertTrue(searched.filtered.contains { $0.id == "one" })
        }
        XCTAssertTrue(RecordingListSnapshot(items: items, storageRoots: roots, sort: .nameAscending, term: "absent").filtered.isEmpty)
    }

    func testSnapshotOrdersAllLevelsLikeTheCatalogueForEverySortDirection() {
        let items = [item("one", "Crime: Episode 10", "Crime", date: 30, duration: 200),
                     item("two", "Crime: Episode 2", "Crime", date: 10, duration: 100),
                     item("three", "Nested: Z", "Crime/Nested", date: 50, duration: 300),
                     item("four", "Nested: A", "Crime/Nested", date: 70, duration: 500),
                     item("single", "Alone", "Single", date: 80, duration: 400)]
        for sort in RecordingSort.allCases {
            let snapshot = RecordingListSnapshot(items: items, storageRoots: roots, sort: sort, term: "")
            XCTAssertEqual(snapshot.rootEntries.map(\.id), sort.sorted(folders: snapshot.tree.folders, recordings: snapshot.tree.unfiled).map(\.id))
            func check(_ folders: [RecordingFolder], ancestors: [String]) {
                for folder in folders {
                    let names = ancestors + [folder.name]
                    XCTAssertEqual(snapshot.folderEntries[folder.id]?.map(\.id),
                                   sort.sorted(folders: folder.folders, recordings: folder.recordings, within: names).map(\.id))
                    check(folder.folders, ancestors: names)
                }
            }
            check(snapshot.tree.folders, ancestors: [])
        }
    }

    func testChannelAndUnwatchedFiltersKeepSearchOrderAndUsePendingProgress() {
        var first = item("one", "Episode A", "Series")
        first.channelname = "One"
        var second = item("two", "Episode B", "Series")
        second.channelname = "Two"
        var third = item("three", "Episode C", "Series")
        third.channelname = "One"
        let snapshot = RecordingListSnapshot(items: [first, second, third], storageRoots: roots, sort: .nameDescending, term: "Episode")
        XCTAssertEqual(snapshot.channelNames, ["One", "Two"])
        var filters = RecordingFilters(search: "Episode", channel: "One", watch: .unseen)
        let visible = filters.results(in: snapshot, local: { _ in false }) { RecordingProgress(playcount: $0.id == "three" ? 1 : 0) }
        XCTAssertEqual(visible.map(\.id), ["one"])
        filters.watch = .all
        XCTAssertEqual(filters.results(in: snapshot, local: { _ in false }, progress: { $0.progress }).map(\.id), ["three", "one"])
    }

    func testChangingSearchReusesTheSortedCatalogueAndPreservesOlderResults() {
        let cache = RecordingListCache()
        let items = [item("1", "Krimi: Folge 10", "Krimi"), item("2", "Krimi: Folge 2", "Krimi"),
                     item("3", "Reise", "Doku")]
        let all = cache.snapshot(items: items, storageRoots: roots, sort: .nameAscending, search: "")
        let matches = cache.snapshot(items: items, storageRoots: roots, sort: .nameAscending, search: "folge")
        let none = cache.snapshot(items: items, storageRoots: roots, sort: .nameAscending, search: "fehlt")
        XCTAssertTrue(all.catalogue === matches.catalogue && matches.catalogue === none.catalogue)
        XCTAssertEqual(matches.filtered.map(\.id), ["2", "1"])
        XCTAssertTrue(none.filtered.isEmpty)
        XCTAssertEqual(all.filtered.count, 3)
        cache.invalidate()
        let updated = cache.snapshot(items: [items[2]], storageRoots: roots, sort: .nameAscending, search: "folge")
        XCTAssertFalse(updated.catalogue === matches.catalogue)
        XCTAssertTrue(updated.filtered.isEmpty)
    }

    func testCacheReusesLayoutDataButRebuildsForSortSearchLanguageAndInvalidation() {
        let defaults = UserDefaults.standard, old = defaults.object(forKey: "interfaceLanguage")
        defer { if let old { defaults.set(old, forKey: "interfaceLanguage") } else { defaults.removeObject(forKey: "interfaceLanguage") } }
        defaults.set("de", forKey: "interfaceLanguage")
        let cache = RecordingListCache(), items = [item("one", "Title", "Folder")]
        func snapshot(_ sort: RecordingSort = .dateNewest, _ search: String = "") -> RecordingListSnapshot {
            cache.snapshot(items: items, storageRoots: roots, sort: sort, search: search)
        }
        let first = snapshot()
        for width in [280.0, 400, 620, 1000] {
            let next = snapshot()
            _ = next.columns.visibility(inListWidth: width)
            XCTAssertTrue(next === first)
        }
        XCTAssertFalse(first === snapshot(.nameAscending))
        let search = snapshot(.nameAscending, "Title")
        XCTAssertFalse(search === snapshot(.nameAscending, "absent"))
        XCTAssertTrue(snapshot(.nameAscending, "absent") === snapshot(.nameAscending, " absent "))
        let german = snapshot()
        defaults.set("en", forKey: "interfaceLanguage")
        let english = snapshot()
        XCTAssertFalse(german === english)
        XCTAssertNotEqual(german.rows["one"]?.description, english.rows["one"]?.description)
        cache.invalidate()
        XCTAssertFalse(english === snapshot())
    }
}
