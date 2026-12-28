import Foundation

/// One catalogue per connection. Never join titles or recording IDs across servers.
struct GuideLibrary {
    struct Match: Identifiable {
        let item: SavedRecording
        let title: String
        let possibleDuplicate: Bool
        var id: String { item.id }
    }

    let revision = UUID()
    private let series: RecordingSeriesIndex
    private let recordings: [String: SavedRecording]

    init(recordings: [SavedRecording], downloads: [SavedRecording] = [], roots: [RecordingStorage] = []) {
        var byID = [String: SavedRecording]()
        for item in recordings + downloads where item.canPlay && !item.isRunning && item.offlineSeriesScope == nil {
            if byID[item.id] == nil { byID[item.id] = item }
        }
        self.recordings = byID
        series = RecordingSeriesIndex(Array(byID.values), storageRoots: roots)
    }

    static func load(api: API, downloads: [SavedRecording]) async throws -> Self {
        guard !api.connection.isRemote else { return Self(recordings: []) }
        async let storage = try? api.recordingStorageRoots()
        let items = try await api.savedRecordings()
        let roots = await storage
        try Task.checkCancellation()
        return Self(recordings: items, downloads: downloads, roots: roots ?? [])
    }

    func matches(_ event: Programme) -> [Match] {
        let explicit = RecordingTitle.explicitSeries(in: event.details)
        let seriesTitle = explicit ?? series.matchingTitle(event.title ?? "")
        var items = series.episodes(titled: seriesTitle)
        let episode = RecordingEpisodeNumber(season: event.seasonNumber, episode: event.episodeNumber)
        let eventName = RecordingTitle.display(event.title ?? "", subtitle: event.subtitle, detail: event.details)
        let eventSuffix = Self.episodeTitle(eventName, series: seriesTitle)
        if let id = event.dvrUuid, let linked = recordings[id], linked.channel == nil || linked.channel == event.channelUuid,
           !items.contains(where: { $0.id == id }) {
            items.append(linked)
        }
        var same = [Match](), others = [Match]()
        for item in items.reversed() {
            let number = RecordingEpisodeNumber(item.episode_disp)
            let name = Self.episodeTitle(item.name, series: seriesTitle)
            let duplicate: Bool
            if item.id == event.dvrUuid && (item.channel == nil || item.channel == event.channelUuid) {
                duplicate = true
            } else if let episode, let number, episode.season > 0 && number.season > 0 {
                duplicate = episode == number
            } else if let number, let season = event.seasonNumber, season > 0 && number.season > 0 && season != number.season {
                duplicate = false
            } else if let episode, let number, episode.episode != number.episode {
                duplicate = false
            } else {
                duplicate = eventSuffix != nil && name.map(RecordingSeriesIndex.normalizedTitle) == eventSuffix.map(RecordingSeriesIndex.normalizedTitle)
            }
            let title = [number?.label, name ?? (number == nil ? item.name : nil)].compactMap { $0 }.joined(separator: " · ")
            let match = Match(item: item, title: title, possibleDuplicate: duplicate)
            if duplicate { same.append(match) } else { others.append(match) }
        }
        return same + others
    }

    private static func episodeTitle(_ name: String, series: String) -> String? {
        let title = RecordingTitle.withoutFolderPrefix(name, folders: [series])
        guard !title.isEmpty, RecordingSeriesIndex.normalizedTitle(title) != RecordingSeriesIndex.normalizedTitle(series) else { return nil }
        return title
    }
}
