import Foundation

/// Text and ordering belong to a catalogue revision, not to each scroll/layout pass.
final class RecordingListCatalogue {
    let channelNames: [String]
    let tree: RecordingFolderTree
    let columns: RecordingMetadataColumns
    let rows: [String: RecordingListRow]
    let rootEntries: [RecordingListEntry]
    let folderEntries: [String: [RecordingListEntry]]
    let ordered: [SavedRecording]
    lazy var series = RecordingSeriesIndex(ordered) { rows[$0.id]?.seriesTitle }

    init(items: [SavedRecording], storageRoots: [RecordingStorage], sort: RecordingSort) {
        channelNames = Set(items.compactMap(\.channelname).filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let folders = RecordingFolderTree(items: items, storageRoots: storageRoots)
        let tree = folders.flatteningSingleRecordingFolders()
        self.tree = tree
        var folderNames = [String: String]()
        func collect(_ folders: [RecordingFolder]) {
            for folder in folders { folderNames[folder.id] = folder.name; collect(folder.folders) }
        }
        collect(folders.folders)
        let rows = Dictionary(uniqueKeysWithValues: items.map { item in
            (item.id, RecordingListRow(item: item, folder: tree.paths[item.id],
                                      ancestors: (tree.ancestors[item.id] ?? []).compactMap { folderNames[$0] },
                                      seriesFolders: (folders.ancestors[item.id] ?? []).compactMap { folderNames[$0] }))
        })
        self.rows = rows
        columns = RecordingMetadataColumns(rows: Array(rows.values))
        let names = rows.mapValues(\.fullName)
        rootEntries = sort.sorted(folders: tree.folders, recordings: tree.unfiled, names: names)
        var children = [String: [RecordingListEntry]]()
        func prepare(_ folders: [RecordingFolder], within ancestors: [String]) {
            for folder in folders {
                let path = ancestors + [folder.name]
                children[folder.id] = sort.sorted(folders: folder.folders, recordings: folder.recordings, within: path, names: names)
                prepare(folder.folders, within: path)
            }
        }
        prepare(tree.folders, within: [])
        folderEntries = children
        ordered = sort.sorted(items, names: names)
    }
}

final class RecordingListSnapshot {
    let catalogue: RecordingListCatalogue
    let filtered: [SavedRecording]
    let term: String

    var channelNames: [String] { catalogue.channelNames }
    var tree: RecordingFolderTree { catalogue.tree }
    var columns: RecordingMetadataColumns { catalogue.columns }
    var rows: [String: RecordingListRow] { catalogue.rows }
    var rootEntries: [RecordingListEntry] { catalogue.rootEntries }
    var folderEntries: [String: [RecordingListEntry]] { catalogue.folderEntries }

    init(catalogue: RecordingListCatalogue, term: String) {
        self.catalogue = catalogue
        self.term = term
        filtered = term.isEmpty ? catalogue.ordered : catalogue.ordered.filter { catalogue.rows[$0.id]?.matches(term) == true }
    }

    convenience init(items: [SavedRecording], storageRoots: [RecordingStorage], sort: RecordingSort, term: String) {
        self.init(catalogue: RecordingListCatalogue(items: items, storageRoots: storageRoots, sort: sort), term: term)
    }
}

struct RecordingListRow {
    let item: SavedRecording
    let fullName: String
    let folderTitle: String
    let seriesTitle: String?
    let episodeTitle: String
    let fullDate: String?
    let date: String?
    let duration: String?
    let description: String
    let statusLabel: String
    let playLabel: String
    let deleteHelp: String
    let deleteLabel: String
    let deletingLabel: String
    private let searchable: [String]

    init(item: SavedRecording, folder: String?, ancestors: [String], seriesFolders: [String]) {
        self.item = item
        let name = item.name, date = item.compactDateLabel, fullDate = item.dateLabel, duration = item.compactDurationLabel
        fullName = name
        let episode = RecordingEpisodeNumber(item.episode_disp)
        let seriesTitle = item.seriesTitle(in: seriesFolders)
        self.seriesTitle = seriesTitle
        let shortTitle = RecordingTitle.withoutFolderPrefix(name, folders: [seriesTitle ?? ""])
        episodeTitle = episode.map { $0.label + " · " + shortTitle } ?? shortTitle
        folderTitle = RecordingTitle.withoutFolderPrefix(name, folders: ancestors)
        self.date = date; self.fullDate = fullDate; self.duration = duration
        statusLabel = item.statusLabel
        let durationDescription = duration.map { L10n.text("recordingDurationValue", $0) } ?? L10n.text("recordingDurationUnavailable")
        description = [item.statusLabel, name, item.channelname, fullDate, durationDescription, folder]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        playLabel = L10n.text("playRecording", name)
        deleteHelp = L10n.text(item.isRunning ? "recordingDeleteRunning" : "deleteRecordingNamed", name)
        deleteLabel = L10n.text("deleteRecordingNamed", name)
        deletingLabel = L10n.text("deletingRecording", name)
        searchable = [name, item.channelname, item.subtitleText, item.detail, item.episode_disp, episode?.label, seriesTitle, folder].compactMap { $0 }
    }

    func matches(_ term: String) -> Bool { searchable.contains { $0.localizedStandardContains(term) } }
}

/// UI-only state (selection, mute, expansion and pane width) does not invalidate it.
final class RecordingListCache {
    private struct Key: Equatable {
        let sort: RecordingSort
        let language: AppLanguage
        let clockFormat: ClockFormat
        let timeZone: String
    }
    private var cached: (key: Key, value: RecordingListSnapshot)?

    func invalidate() { cached = nil }

    func snapshot(items: @autoclosure () -> [SavedRecording], storageRoots: [RecordingStorage], sort: RecordingSort, search: String) -> RecordingListSnapshot {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Key(sort: sort, language: L10n.language, clockFormat: .current, timeZone: TimeZone.current.identifier)
        let catalogue: RecordingListCatalogue
        if let cached, cached.key == key {
            if cached.value.term == term { return cached.value }
            catalogue = cached.value.catalogue
        } else {
            catalogue = RecordingListCatalogue(items: items(), storageRoots: storageRoots, sort: sort)
        }
        let result = RecordingListSnapshot(catalogue: catalogue, term: term)
        cached = (key, result)
        return result
    }
}
