import Foundation

enum AutoTimerTimeWindow: Equatable, Sendable {
    case anyTime
    case between(start: Int, end: Int)

    var serverBounds: (String, String) {
        guard case let .between(start, end) = self else { return ("Any", "Any") }
        func formatted(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        return (formatted(start), formatted(end))
    }

    init(start: String?, end: String?) {
        // TVHeadend only applies a time window when both bounds are present.
        if let from = Self.minuteOfDay(start), let to = Self.minuteOfDay(end) {
            self = .between(start: from, end: to)
        } else { self = .anyTime }
    }

    private static func minuteOfDay(_ value: String?) -> Int? {
        guard let value else { return nil }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }
}

extension AutoRecordingRule {
    /// A DVR entry's autorec UUID is authoritative. Without one, compare the
    /// broadcast with the rule, including disabled rules the user can re-enable.
    func covers(_ event: Programme, channelTags: [String], linkedIDs: Set<String>, timeZone: TimeZone = .autoupdatingCurrent) -> Bool {
        if linkedIDs.contains(id) { return true }
        return matches(event, channelTags: channelTags, timeZone: timeZone, titlePattern: nil)
    }

    func matches(_ event: Programme, channelTags: [String], timeZone: TimeZone,
                 titlePattern: NSRegularExpression?, serverMatchedText: Bool = false) -> Bool {
        if let channel, !channel.isEmpty, channel != event.channelUuid { return false }
        if let tag, !tag.isEmpty, !channelTags.contains(tag) { return false }

        guard matchesStart(of: event, in: timeZone) else { return false }
        // These older TVHeadend filters depend on metadata absent from the EPG response.
        if brand?.isEmpty == false || season?.isEmpty == false { return false }

        let duration = event.stop - event.start
        guard duration >= Double(minduration ?? 0),
              (maxduration ?? 0) <= 0 || duration <= Double(maxduration ?? 0),
              within(event.copyright_year, minimum: minyear, maximum: maxyear),
              within(event.seasonNumber, minimum: minseason, maximum: maxseason),
              (event.starRating ?? 0) >= (star_rating ?? 0) else { return false }
        switch btype ?? 0 {
        case 0: break
        case 1: if event.repeat == 1 { return false }
        case 2: if event.repeat != 1 { return false }
        case 3: if event.new != 1 { return false }
        default: return false
        }
        let categories = [cat1, cat2, cat3].compactMap { $0 }.filter { !$0.isEmpty }
        guard categories.allSatisfy({ event.category?.contains($0) == true }) else { return false }
        if let genre = content_type, genre > 0,
           event.genre?.contains(where: { $0 == genre || (genre & 15 == 0 && $0 >> 4 == genre >> 4) }) != true { return false }

        if let serieslink, !serieslink.isEmpty { return serieslink == event.serieslinkUri }
        if let title, !title.isEmpty {
            if serverMatchedText { return true }
            guard mergetext != true else { return false }
            let fields = fulltext == true ? [event.title, event.subtitle, event.summary, event.description] : [event.title]
            guard let regex = titlePattern ?? (try? NSRegularExpression(pattern: title, options: .caseInsensitive)) else { return false }
            return fields.compactMap { $0 }.contains { text in
                regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
            }
        }
        // TVHeadend rejects a completely unrestricted rule.
        return channel?.isEmpty == false || tag?.isEmpty == false || !categories.isEmpty || (content_type ?? 0) > 0
            || (minduration ?? 0) > 0 || (1...86_400).contains(maxduration ?? 0)
            || [minyear, maxyear, minseason, maxseason].contains { ($0 ?? 0) > 0 }
    }

    private func matchesStart(of event: Programme, in timeZone: TimeZone) -> Bool {
        let days = weekdays.map(Set.init)
        let checksDay = days.map { !$0.isSuperset(of: 1...7) } ?? false
        let window = timeWindow
        guard checksDay || window != .anyTime else { return true }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: event.startDate)
        guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute else { return false }
        // Foundation counts Sunday as 1. TVHeadend counts Monday as 1.
        if let days, !days.contains((weekday + 5) % 7 + 1) { return false }
        guard case let .between(after, before) = window else { return true }
        let time = hour * 60 + minute
        if after > before { return time >= after || time <= before }
        return (after...before).contains(time)
    }

    var scheduleLabel: String? {
        var parts = [String]()
        if let weekdays {
            let days = (1...7).filter(weekdays.contains)
            if !days.isEmpty && days.count < 7 {
                var calendar = Calendar(identifier: .gregorian)
                calendar.locale = L10n.language.locale
                let names = calendar.shortWeekdaySymbols
                parts.append(days.map { names[$0 % 7] }.joined(separator: ", "))
            }
        }
        if case let .between(after, before) = timeWindow {
            // The bounds are wall-clock minutes, independent of the Mac's UTC offset.
            let format = Date.FormatStyle(date: .omitted, time: .shortened,
                                          locale: ClockFormat.current.locale(L10n.language.locale), timeZone: .gmt)
            let from = Date(timeIntervalSince1970: Double(after * 60)).formatted(format)
            let to = Date(timeIntervalSince1970: Double(before * 60)).formatted(format)
            parts.append(from + "–" + to)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func within(_ value: Int?, minimum: Int?, maximum: Int?) -> Bool {
        guard let value, value > 0 else { return true }
        return value >= (minimum ?? 0) && ((maximum ?? 0) <= 0 || value <= (maximum ?? 0))
    }
}
