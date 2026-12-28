import Foundation

extension GlobalSearch {
    enum Period: String, CaseIterable {
        case all = "searchAllDates", today = "guideToday", tomorrow = "nextDay", week = "searchWeek"

        func interval(from now: Date, calendar: Calendar = .current) -> DateInterval? {
            guard self != .all else { return nil }
            let start = calendar.startOfDay(for: now)
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: start),
                  let end = calendar.date(byAdding: .day, value: self == .week ? 7 : 1, to: self == .tomorrow ? tomorrow : start)
            else { return nil }
            return DateInterval(start: self == .tomorrow ? tomorrow : now, end: end)
        }
    }

    enum Order: String, CaseIterable {
        case relevance = "searchRelevance", time = "searchTime", title = "searchTitle"
    }

    struct Words {
        let term: String
        let tokens: [String]
        init(_ text: String) {
            term = text.trimmingCharacters(in: .whitespacesAndNewlines)
            tokens = term.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        // Every word must match. A channel can narrow a programme query,
        // but the programme itself must contribute at least one match.
        func matches(fields: [String?], channel: String?, requireContent: Bool) -> Bool {
            let text = fields.compactMap { $0 }
            var content = false
            for token in tokens {
                if text.contains(where: { $0.localizedStandardContains(token) }) { content = true }
                else if channel?.localizedStandardContains(token) != true { return false }
            }
            return !tokens.isEmpty && (content || !requireContent)
        }

        func pattern(channels: [String]) -> String {
            func anyOf(_ words: [String]) -> String {
                words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            }
            guard tokens.count > 1, !channels.isEmpty else { return anyOf(tokens) }
            // A word absent from all channel names must appear in the content.
            let longestFirst = tokens.sorted { $0.count > $1.count }
            if let anchor = longestFirst.first(where: { token in !channels.contains { $0.localizedStandardContains(token) } }) {
                return anyOf([anchor])
            }
            // Even when every word names some channel, the words must fit on
            // the same one. Once they don't, at least one must match content.
            // This avoids flooding "Tagesschau Das Erste HD" with hits for "HD".
            var candidates = channels
            var required = [String]()
            for word in longestFirst {
                required.append(word)
                candidates.removeAll { !$0.localizedStandardContains(word) }
                if candidates.isEmpty { break }
            }
            return anyOf(required)
        }

        func score(_ title: String) -> Int {
            if title.localizedCaseInsensitiveCompare(term) == .orderedSame { return 1000 }
            if title.localizedStandardContains(term) { return 900 }
            return tokens.filter { title.localizedStandardContains($0) }.count
        }
    }

    static func sorted(_ hits: [GlobalSearchHit], order: Order, term: String) -> [GlobalSearchHit] {
        let words = Words(term)
        let ranked = hits.map { (hit: $0, rank: order == .relevance ? words.score($0.title) : 0) }
        return ranked.sorted { a, b in
            if a.rank != b.rank { return a.rank > b.rank }
            if order != .title, a.hit.airtime != b.hit.airtime {
                return a.hit.id.kind == .recording ? a.hit.airtime > b.hit.airtime : a.hit.airtime < b.hit.airtime
            }
            let result = a.hit.title.localizedStandardCompare(b.hit.title)
            if result != .orderedSame { return result == .orderedAscending }
            return (a.hit.id.server ?? "", a.hit.id.item) < (b.hit.id.server ?? "", b.hit.id.item)
        }.map(\.hit)
    }

    static func recordedIDs(programmes: [GlobalSearchHit], recordings: [GlobalSearchHit]) async -> Set<GlobalSearchHit.ID> {
        let grouped = Dictionary(grouping: recordings, by: { $0.id.server })
        var matches = Set<GlobalSearchHit.ID>()
        for (server, hits) in grouped where server != nil {
            let items = hits.compactMap { hit -> SavedRecording? in
                guard case .recording(let item) = hit.value, !item.isRunning else { return nil }
                return item
            }
            let library = GuideLibrary(recordings: items)
            let broadcasts = Dictionary(grouping: items.filter { ($0.broadcast ?? 0) > 0 }, by: \.broadcast)
            for hit in programmes where hit.id.server == server {
                guard case .programme(let event) = hit.value else { continue }
                let linked = broadcasts[event.id]?.contains { $0.channel == nil || $0.channel == event.channelUuid } == true
                if linked || library.matches(event).contains(where: \.possibleDuplicate) {
                    matches.insert(hit.id)
                }
            }
        }
        return matches
    }
}

extension GlobalSearchHit {
    var resultTitle: String {
        guard case .programme(let event) = value else { return title }
        let number = RecordingEpisodeNumber(season: event.seasonNumber, episode: event.episodeNumber)
        let subtitle = event.subtitle.flatMap { $0.isEmpty || $0 == title ? nil : $0 }
        return [title, number?.label, subtitle].compactMap { $0 }.joined(separator: " · ")
    }

    var images: [String] {
        switch value {
        case .channel: return []
        case .programme(let event): return event.imageReferences
        case .recording(let item): return item.imageReferences
        }
    }

    var channelID: String? {
        switch value {
        case .channel(let channel): return channel.uuid
        case .programme(let event): return event.channelUuid
        case .recording(let item): return item.channel
        }
    }

    var airtime: TimeInterval {
        switch value {
        case .channel: return 0
        case .programme(let event): return event.start
        case .recording(let item): return item.start ?? 0
        }
    }
}
