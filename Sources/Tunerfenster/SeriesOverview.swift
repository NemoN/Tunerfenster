import Foundation

struct SeriesOverview {
    let title: String
    let episodes: [SavedRecording]
    let planned: [SavedRecording]
    let airings: [Programme]
    let rules: [AutoRecordingRule]
    var partial = false

    init(title: String, episodes: [SavedRecording], planned: [SavedRecording] = [],
         airings: [Programme] = [], rules: [AutoRecordingRule] = []) {
        self.title = title
        self.episodes = episodes
        let key = RecordingSeriesIndex.normalizedTitle(title)
        let matches: (String?) -> Bool = { candidate in
            guard let candidate, !key.isEmpty else { return false }
            return RecordingSeriesIndex.normalizedTitle(candidate) == key ||
                RecordingTitle.withoutFolderPrefix(candidate, folders: [title]) != candidate
        }
        let scheduled = planned.filter { matches($0.seriesTitle) && !$0.isRunning }
        self.planned = scheduled
        let ids = Set(scheduled.compactMap(\.broadcast))
        let upcoming = airings.filter { event in
            guard matches(RecordingTitle.explicitSeries(in: event.details) ?? event.title) else { return false }
            return !ids.contains(event.id) && !scheduled.contains { item in
                item.id == event.dvrUuid || (item.channel == event.channelUuid && item.start == event.start)
            }
        }
        self.airings = upcoming
        let linked = Set((episodes + scheduled).compactMap(\.autorec).filter { !$0.isEmpty })
        let links = Set(upcoming.compactMap(\.serieslinkUri).filter { !$0.isEmpty })
        self.rules = rules.filter {
            linked.contains($0.id) || $0.serieslink.map(links.contains) == true ||
                $0.title == NSRegularExpression.escapedPattern(for: title) || $0.title == title
        }
    }

    var seasons: [Int] {
        let saved = (episodes + planned).compactMap { RecordingEpisodeNumber($0.episode_disp)?.season }
        return Set(saved + airings.compactMap(\.seasonNumber)).filter { $0 > 0 }.sorted()
    }

    func missing(in season: Int?) -> [RecordingEpisodeNumber] {
        let numbered = Set(episodes.compactMap { RecordingEpisodeNumber($0.episode_disp) })
        let bySeason = Dictionary(grouping: numbered, by: \.season)
        var result = [RecordingEpisodeNumber]()
        for (number, entries) in bySeason where number > 0 && (season == nil || season == number) {
            guard let last = entries.map(\.episode).max(), (2...1000).contains(last) else { continue }
            for index in 1..<last {
                if let value = RecordingEpisodeNumber(season: number, episode: index), !numbered.contains(value) {
                    result.append(value)
                }
            }
        }
        return result.sorted()
    }

    func next(in season: Int?, seen: (SavedRecording) -> Bool, available: (SavedRecording) -> Bool) -> SavedRecording? {
        let watched = Set(episodes.filter(seen).compactMap { RecordingEpisodeNumber($0.episode_disp) })
        return episodes.first { item in
            let number = RecordingEpisodeNumber(item.episode_disp)
            return (season == nil || number?.season == season) && !item.isRunning && available(item)
                && !seen(item) && number.map(watched.contains) != true
        }
    }

    static func load(title: String, episodes: [SavedRecording]?, source: RecordingServerSource,
                     language: AppLanguage) async -> Self {
        guard let api = source.api, !api.connection.isRemote else {
            return Self(title: title, episodes: episodes ?? [])
        }
        async let timers = try? api.plannedRecordings()
        async let rules = try? api.autoRecordingRules()
        var seriesTitle = title
        var saved = episodes
        if saved == nil {
            async let roots = try? api.recordingStorageRoots()
            if let all = try? await api.savedRecordings() {
                let index = await RecordingSeriesIndex(all.filter(\.isExisting), storageRoots: roots ?? [])
                seriesTitle = index.matchingTitle(title)
                saved = index.episodes(titled: seriesTitle)
            }
        }
        let query = AutoTimerPreviewSearch(rule: AutoRecordingRule(uuid: "", title: NSRegularExpression.escapedPattern(for: seriesTitle)),
                                           language: language)
        async let upcoming = try? query.load(from: api, timeZone: source.timeZone)
        let (planned, events, linked) = await (timers, upcoming, rules)
        var overview = Self(title: seriesTitle, episodes: saved ?? [], planned: planned ?? [],
                            airings: events ?? [], rules: linked ?? [])
        overview.partial = planned == nil || events == nil || linked == nil || saved == nil
        return overview
    }
}
