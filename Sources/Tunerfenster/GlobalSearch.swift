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

    static func programmes(in sources: [RecordingServerSource], term: String, language: AppLanguage, now: Date) async -> Batch {
        var result = await load(sources) { source, api in
            let page = try await api.searchProgrammes(term: term, language: language, now: now)
            let hits = page.entries.filter { event in
                event.start.isFinite && event.stop.isFinite && event.stop > event.start && event.stopDate > now &&
                    [event.title, event.subtitle, event.summary, event.description].compactMap { $0 }
                        .contains { $0.localizedStandardContains(term) }
            }
                .map { GlobalSearchHit(source: source, value: .programme($0)) }
            return Batch(hits: hits, hasMore: (page.total ?? page.totalCount ?? page.entries.count) > limit)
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
            return Batch(hits: items.filter(\.canPlay).map { GlobalSearchHit(source: source, value: .recording($0)) })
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
            }
            result.hits = unique(result.hits)
            return result
        }
    }
}

extension API {
    func searchProgrammes(term: String, language: AppLanguage, now: Date) async throws -> GridResponse<Programme> {
        let filter = #"[{"field":"stop","type":"numeric","comparison":"gt","value":\#(Int(now.timeIntervalSince1970))}]"#
        return try await read("epg/events/grid", query: [
            .init(name: "title", value: NSRegularExpression.escapedPattern(for: term)),
            .init(name: "fulltext", value: "1"),
            .init(name: "lang", value: language == .german ? "deu" : "eng"),
            .init(name: "filter", value: filter),
            .init(name: "sort", value: "start"), .init(name: "dir", value: "ASC"),
            .init(name: "limit", value: String(GlobalSearch.limit + 1))
        ])
    }
}
