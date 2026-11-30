import Foundation

/// Only changes to the server-side search require a fresh EPG. Weekdays and
/// start times are evaluated against the same candidates as the user edits.
struct AutoTimerPreviewSearch: Hashable {
    let title: String
    let channel: String
    let tag: String
    let fullText: Bool
    let mergedText: Bool
    let language: AppLanguage

    init(rule: AutoRecordingRule, language: AppLanguage) {
        title = (rule.serieslink ?? "").isEmpty ? rule.title ?? "" : ""
        channel = rule.channel ?? ""
        tag = rule.tag ?? ""
        fullText = rule.fulltext == true && !title.isEmpty
        mergedText = rule.mergetext == true && !title.isEmpty
        self.language = language
    }

    func load(from api: API, now: Date = .now, timeZone: TimeZone) async throws -> [Programme] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let end = calendar.date(byAdding: .day, value: 14, to: now) ?? now.addingTimeInterval(14 * 86_400)
        let range = now.timeIntervalSince1970..<end.timeIntervalSince1970
        var items = [GuideQuery.timeFilter(range), URLQueryItem(name: "sort", value: "start"),
                     URLQueryItem(name: "dir", value: "ASC"),
                     URLQueryItem(name: "lang", value: language == .german ? "deu" : "eng")]
        if !title.isEmpty { items.append(.init(name: "title", value: title)) }
        if !channel.isEmpty { items.append(.init(name: "channel", value: channel)) }
        if !tag.isEmpty { items.append(.init(name: "channelTag", value: tag)) }
        if fullText { items.append(.init(name: "fulltext", value: "1")) }
        if mergedText { items.append(.init(name: "mergetext", value: "1")) }
        let events: [Programme] = try await api.all("epg/events/grid", query: items)
        var seen = Set<Int>()
        return events.filter { $0.stop > $0.start && $0.stop > range.lowerBound && $0.start < range.upperBound && seen.insert($0.id).inserted }
            .sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
    }
}

struct AutoTimerPreviewFilter: Equatable {
    let rule: AutoRecordingRule
    let channels: [Channel]
    let timeZone: TimeZone

    func matches(in events: [Programme], now: Date = .now) async throws -> [Programme] {
        let tags = Dictionary(channels.map { ($0.uuid, $0.tags ?? []) }, uniquingKeysWith: { first, _ in first })
        let hasSeriesLink = !(rule.serieslink ?? "").isEmpty
        let serverMatchedText = rule.fulltext == true || rule.mergetext == true
        // For full or merged text TVHeadend can also search credits and keywords
        // that the programme grid does not return.
        let pattern = hasSeriesLink || serverMatchedText ? nil : rule.title.flatMap {
            try? NSRegularExpression(pattern: $0, options: .caseInsensitive)
        }
        return try events.filter { event in
            try Task.checkCancellation()
            return event.stop > now.timeIntervalSince1970 &&
                rule.matches(event, channelTags: tags[event.channelUuid] ?? [], timeZone: timeZone,
                             titlePattern: pattern, serverMatchedText: serverMatchedText)
        }
    }
}
