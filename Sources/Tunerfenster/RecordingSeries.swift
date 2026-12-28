import Foundation

enum RecordingGrouping: String {
    case folders, series
    static let preferenceKey = "recordingLibraryGrouping"
}

struct RecordingEpisodeNumber: Equatable, Comparable, Hashable {
    let season: Int
    let episode: Int

    private static let patterns = [
        #"(?i)^\s*(?:(?:season|staffel|s)\s*(\d+)(?:/\d+)?[\s.,-]*)?(?:episode|folge|e)\s*(\d+)(?:/\d+)?\s*$"#,
        #"(?i)^\s*(\d+)x(\d+)\s*$"#
    ].map { try! NSRegularExpression(pattern: $0) }

    init?(season: Int?, episode: Int?) {
        guard let episode, episode > 0 else { return nil }
        self.season = max(0, season ?? 0)
        self.episode = episode
    }

    init?(_ text: String?) {
        guard let text else { return nil }
        let string = text as NSString
        for pattern in Self.patterns {
            guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: string.length)),
                  let episode = Int(string.substring(with: match.range(at: 2))), episode > 0 else { continue }
            let seasonRange = match.range(at: 1)
            if seasonRange.location == NSNotFound { season = 0 }
            else if let value = Int(string.substring(with: seasonRange)) { season = value }
            else { continue }
            self.episode = episode
            return
        }
        return nil
    }

    var label: String {
        season > 0 ? L10n.text("librarySeasonEpisode", String(season), String(episode)) :
            L10n.text("libraryEpisode", String(episode))
    }

    static func < (lhs: Self, rhs: Self) -> Bool { (lhs.season, lhs.episode) < (rhs.season, rhs.episode) }
}

struct RecordingSeriesIndex {
    struct Key: Hashable {
        let scope: String?
        let title: String?
        let singleID: String?
    }

    struct Group: Identifiable {
        let id: Key
        let title: String
        let episodes: [SavedRecording]
    }

    private let keys: [String: Key]
    private let groups: [Key: Group]
    private let numbers: [String: RecordingEpisodeNumber]

    init(_ items: [SavedRecording], storageRoots: [RecordingStorage]) {
        let folders = RecordingFolderTree(items: items, storageRoots: storageRoots)
        let names = folders.folderNames
        self.init(items) { item in
            item.seriesTitle(in: (folders.ancestors[item.id] ?? []).compactMap { names[$0] })
        }
    }

    init(_ items: [SavedRecording], seriesTitle: (SavedRecording) -> String? = { $0.seriesTitle }) {
        var keys = [String: Key]()
        var grouped = [Key: [SavedRecording]]()
        var titles = [Key: String]()
        var numbers = [String: RecordingEpisodeNumber]()
        for item in items {
            let title = seriesTitle(item)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = title.map(Self.normalizedTitle)
            let key = Key(scope: item.offlineSeriesScope, title: normalized, singleID: (normalized ?? "").isEmpty ? item.id : nil)
            keys[item.id] = key
            grouped[key, default: []].append(item)
            titles[key] = titles[key] ?? title
            numbers[item.id] = RecordingEpisodeNumber(item.episode_disp)
        }
        self.keys = keys
        self.numbers = numbers
        groups = grouped.mapValues { items in
            let key = keys[items[0].id]!
            let byAirDate = items.sorted {
                let lhs = $0.start ?? .greatestFiniteMagnitude, rhs = $1.start ?? .greatestFiniteMagnitude
                return lhs == rhs ? $0.id < $1.id : lhs < rhs
            }
            // Keep unnumbered episodes in their air-date slots. Mixing pairwise
            // date/episode comparisons would not give a transitive ordering.
            var numbered = byAirDate.compactMap { item in numbers[item.id].map { (item, $0) } }
                .sorted { $0.1 < $1.1 }.makeIterator()
            let ordered = byAirDate.map { numbers[$0.id] == nil ? $0 : numbered.next()!.0 }
            return Group(id: key, title: titles[key] ?? items[0].programmeTitle, episodes: ordered)
        }
    }

    static func normalizedTitle(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    // The EPG also offers a single recorded episode, even when the library
    // has too few episodes to show a group in the series view.
    func episodes(titled title: String) -> [SavedRecording] {
        groups[Key(scope: nil, title: Self.normalizedTitle(title), singleID: nil)]?.episodes ?? []
    }

    /// Some providers combine series and episode names. Prefer the whole
    /// title, then the longest prefix actually present in this library.
    func matchingTitle(_ title: String) -> String {
        guard !title.isEmpty, episodes(titled: title).isEmpty else { return title }
        for index in title.indices.reversed() where ":–—".contains(title[index]) || title[index...].hasPrefix(" - ") {
            let prefix = title[..<index].trimmingCharacters(in: .whitespaces)
            if !episodes(titled: prefix).isEmpty,
               RecordingTitle.withoutFolderPrefix(title, folders: [prefix]) != title { return prefix }
        }
        return title
    }

    func group(for key: Key) -> Group? { groups[key] }

    func key(for id: String?) -> Key? { id.flatMap { keys[$0] } }

    func visibleGroups(for items: [SavedRecording]) -> [Group] {
        let visible = Set(items.map(\.id))
        var seen = Set<Key>()
        return items.compactMap { item in
            // A filtered result can contain just one episode of a series.
            guard let key = keys[item.id], seen.insert(key).inserted,
                  let group = groups[key], group.episodes.count > 1 else { return nil }
            return Group(id: key, title: group.title, episodes: group.episodes.filter { visible.contains($0.id) })
        }
    }

    func next(after id: String, seen: (SavedRecording) -> Bool, available: (SavedRecording) -> Bool) -> SavedRecording? {
        guard let key = keys[id], let episodes = groups[key]?.episodes, let index = episodes.firstIndex(where: { $0.id == id }) else { return nil }
        var watchedNumbers = Set(episodes.filter(seen).compactMap { numbers[$0.id] })
        if let currentNumber = numbers[id] { watchedNumbers.insert(currentNumber) }
        return episodes.dropFirst(index + 1).first { item in
            !item.isRunning && available(item) && !seen(item) && !(numbers[item.id].map(watchedNumbers.contains) ?? false)
        }
    }
}
