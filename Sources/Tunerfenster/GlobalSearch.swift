import Foundation

struct GlobalSearchHit: Identifiable, Sendable {
    enum Kind: CaseIterable, Hashable, Sendable {
        case channel, programme, recording

        var titleKey: String {
            switch self {
            case .channel: return "globalSearchChannels"
            case .programme: return "globalSearchProgrammes"
            case .recording: return "recordingsMode"
            }
        }

        var symbol: String {
            switch self {
            case .channel: return "tv"
            case .programme: return "calendar"
            case .recording: return "rectangle.stack.badge.play"
            }
        }
    }

    enum Value: Sendable {
        case channel(Channel)
        case programme(Programme)
        case recording(SavedRecording)
    }

    struct ID: Hashable, Sendable {
        let server: String?
        let kind: Kind
        let item: String
    }

    let source: RecordingServerSource?
    let value: Value
    var isOfflineCopy = false

    var id: ID {
        switch value {
        case .channel(let channel): return ID(server: source?.id, kind: .channel, item: channel.uuid)
        case .programme(let event): return ID(server: source?.id, kind: .programme, item: String(event.id))
        case .recording(let recording): return ID(server: source?.id, kind: .recording, item: recording.id)
        }
    }

    var title: String {
        switch value {
        case .channel(let channel): return channel.name
        case .programme(let event): return event.title ?? L10n.text("globalSearchUntitledProgramme")
        case .recording(let recording): return recording.name
        }
    }

    func liveChannelID(at date: Date) -> String? {
        switch value {
        case .channel(let channel): return channel.uuid
        case .programme(let event): return event.isCurrent(at: date) ? event.channelUuid : nil
        case .recording: return nil
        }
    }
}

enum GlobalSearch {
    static let limit = 50

    enum Action { case play, miniPlayer, schedule }

    struct SourceID: Hashable {
        let server: String
        let api: ObjectIdentifier?
        let localScope: String?

        init(_ source: RecordingServerSource) {
            server = source.id
            api = source.api.map(ObjectIdentifier.init)
            localScope = source.localScope
        }
    }

    struct Batch: Sendable {
        var hits = [GlobalSearchHit]()
        var failed = false
        var hasMore = false
        var next = [String: Int]()
        var timers = [String: GuideRecordingIndex]()
    }

    static func channelNumber(_ channel: Channel, locale: Locale) -> String? {
        guard let number = channel.number, number.isFinite, number > 0 else { return nil }
        return number.formatted(.number.grouping(.never).precision(.fractionLength(0...6)).locale(locale))
    }

    static func matches(_ channel: Channel, term: String, locale: Locale) -> Bool {
        channel.enabled != false && (channel.name.localizedStandardContains(term) ||
            channelNumber(channel, locale: locale)?.hasPrefix(term) == true)
    }

    static func unique(_ hits: [GlobalSearchHit]) -> [GlobalSearchHit] {
        var seen = Set<GlobalSearchHit.ID>()
        return hits.filter { seen.insert($0.id).inserted }
    }

    static func programmes(in sources: [RecordingServerSource], term: String, language: AppLanguage, now: Date,
                           period: Period = .all, channels: [String: [String: String]] = [:],
                           continuing previous: Batch? = nil) async -> Batch {
        let interval = period.interval(from: now)
        let words = Words(term)
        let active = sources.filter { previous == nil || previous?.next[$0.id] != nil }
        var result = await load(active) { source, api in
            let names = channels[source.id] ?? [:]
            let pattern = words.pattern(channels: Array(names.values))
            var offset = previous?.next[source.id] ?? 0
            var batch = Batch()
            // Bound work for sparse multi-word queries. The next click resumes
            // each server independently from the last examined row.
            for _ in 0..<4 {
                try Task.checkCancellation()
                let page = try await api.searchProgrammes(pattern: pattern, language: language, now: now,
                                                          interval: interval, offset: offset)
                let hits = page.entries.compactMap { event -> GlobalSearchHit? in
                    guard event.start.isFinite, event.stop.isFinite, event.stop > event.start, event.stopDate > now,
                          interval.map({ event.startDate < $0.end && (period != .tomorrow || event.startDate >= $0.start) }) ?? true,
                          words.matches(fields: [event.title, event.subtitle, event.summary, event.description],
                                        channel: event.channelName ?? names[event.channelUuid], requireContent: true)
                    else { return nil }
                    return GlobalSearchHit(source: source, value: .programme(event))
                }
                batch.hits += hits
                offset += page.entries.count
                batch.hasMore = !page.entries.isEmpty && ((page.total ?? page.totalCount).map { $0 > offset }
                    ?? (page.entries.count > limit))
                if !batch.hasMore || batch.hits.count >= limit { break }
                // A few incidental matches in a full server page should not
                // hide the requested programme behind repeated "Load more".
                if !batch.hits.isEmpty && (words.tokens.count == 1 || page.entries.count < limit) { break }
            }
            if batch.hasMore { batch.next[source.id] = offset }
            return batch
        }
        if let previous {
            result.hits = unique(previous.hits + result.hits)
            result.failed = result.failed || previous.failed
        }
        result.hits.sort {
            guard case .programme(let first) = $0.value, case .programme(let second) = $1.value else { return false }
            if first.start != second.start { return first.start < second.start }
            if $0.title != $1.title { return $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return ($0.source?.id ?? "", first.id) < ($1.source?.id ?? "", second.id)
        }
        return result
    }

    static func recordings(in sources: [RecordingServerSource]) async -> Batch {
        var result = await load(sources.filter { $0.api?.connection.isRemote == false }) { source, api in
            let items = try await api.savedRecordings()
            let timers = GuideRecordingIndex(recordings: items)
            return Batch(hits: items.filter(\.canPlay).map { GlobalSearchHit(source: source, value: .recording($0)) },
                         timers: [source.id: timers])
        }
        result.hits.sort(by: newestRecordingFirst)
        return result
    }

    static func newestRecordingFirst(_ lhs: GlobalSearchHit, _ rhs: GlobalSearchHit) -> Bool {
        guard case .recording(let a) = lhs.value, case .recording(let b) = rhs.value else { return false }
        let first = a.start ?? 0, second = b.start ?? 0
        if first != second { return first > second }
        return (lhs.source?.id ?? "", a.id) < (rhs.source?.id ?? "", b.id)
    }

    private static func load(_ sources: [RecordingServerSource], fetch: @escaping @Sendable (RecordingServerSource, API) async throws -> Batch) async -> Batch {
        await withTaskGroup(of: Batch.self) { group in
            for source in sources {
                guard let api = source.api else { continue }
                group.addTask {
                    do { return try await fetch(source, api) }
                    catch { return Batch(failed: !Task.isCancelled) }
                }
            }
            var result = Batch()
            for await batch in group {
                result.hits += batch.hits
                result.failed = result.failed || batch.failed
                result.hasMore = result.hasMore || batch.hasMore
                result.timers.merge(batch.timers) { _, timers in timers }
                result.next.merge(batch.next) { _, offset in offset }
            }
            result.hits = unique(result.hits)
            return result
        }
    }
}

extension API {
    func searchProgrammes(pattern: String, language: AppLanguage, now: Date, interval: DateInterval?, offset: Int) async throws -> GridResponse<Programme> {
        var conditions = [#"{"field":"stop","type":"numeric","comparison":"gt","value":\#(Int(now.timeIntervalSince1970))}"#]
        if let interval {
            conditions.append(#"{"field":"start","type":"numeric","comparison":"lt","value":\#(Int(interval.end.timeIntervalSince1970))}"#)
            if interval.start > now {
                conditions.append(#"{"field":"start","type":"numeric","comparison":"gt","value":\#(Int(interval.start.timeIntervalSince1970) - 1)}"#)
            }
        }
        return try await read("epg/events/grid", query: [
            .init(name: "title", value: pattern), .init(name: "fulltext", value: "1"),
            .init(name: "lang", value: language.guideCode),
            .init(name: "filter", value: "[" + conditions.joined(separator: ",") + "]"),
            .init(name: "sort", value: "start"), .init(name: "dir", value: "ASC"),
            .init(name: "start", value: String(offset)), .init(name: "limit", value: String(GlobalSearch.limit + 1))
        ])
    }
}
