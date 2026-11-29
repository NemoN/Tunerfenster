import Foundation

struct GuideTag: Decodable, Identifiable, Sendable {
    let key: String
    let val: String
    var id: String { key }

    var isFavorites: Bool {
        let name = val.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["Favoriten", "Favorites", "Favourites"].contains {
            name.compare($0, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    static func ordered(_ tags: [GuideTag]) -> [GuideTag] {
        tags.sorted {
            if $0.isFavorites != $1.isFavorites { return $0.isFavorites }
            return $0.val.localizedStandardCompare($1.val) == .orderedAscending
        }
    }
}

struct GuideGroupPreferences {
    static let key = "guideGroupsByServer"

    static func selected(serverID: String, tags: [GuideTag], defaults: UserDefaults = .standard) -> String {
        let stored = defaults.dictionary(forKey: key)?[serverID] as? String
        if let stored, stored.isEmpty || tags.contains(where: { $0.key == stored }) { return stored }
        return tags.first(where: \.isFavorites)?.key ?? ""
    }

    static func save(_ tag: String, serverID: String, defaults: UserDefaults = .standard) {
        var values = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        values[serverID] = tag
        defaults.set(values, forKey: key)
    }
}

struct GuideProgrammePlayback {
    static func channel(for event: Programme, channel: Channel?, now: Date) -> Channel? {
        guard event.isCurrent(at: now), let channel, channel.uuid == event.channelUuid else { return nil }
        return channel
    }
}

struct GuideQuery: Equatable, Sendable {
    var day: Date
    var channel = ""
    var tag = ""
    var title = ""
    var nowOnly = false

    func includes(_ event: Programme, calendar: Calendar = .current) -> Bool {
        guard event.stop > event.start, channel.isEmpty || event.channelUuid == channel else { return false }
        guard !nowOnly else { return true }
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        return event.stop > start.timeIntervalSince1970 && event.start < end.timeIntervalSince1970
    }

    func items(language: AppLanguage, offset: Int, calendar: Calendar = .current) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "lang", value: language == .german ? "deu" : "eng"),
                     URLQueryItem(name: "sort", value: "start"), URLQueryItem(name: "dir", value: "ASC"),
                     URLQueryItem(name: "start", value: String(offset)), URLQueryItem(name: "limit", value: "500")]
        if nowOnly {
            items.append(URLQueryItem(name: "mode", value: "now"))
        } else {
            let start = calendar.startOfDay(for: day)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            let filters: [[String: Any]] = [
                ["field": "stop", "type": "numeric", "comparison": "gt", "value": Int(start.timeIntervalSince1970)],
                ["field": "start", "type": "numeric", "comparison": "lt", "value": Int(end.timeIntervalSince1970)]
            ]
            if let data = try? JSONSerialization.data(withJSONObject: filters, options: [.sortedKeys]),
               let json = String(data: data, encoding: .utf8) {
                items.append(URLQueryItem(name: "filter", value: json))
            }
        }
        if !channel.isEmpty { items.append(URLQueryItem(name: "channel", value: channel)) }
        if !tag.isEmpty { items.append(URLQueryItem(name: "channelTag", value: tag)) }
        let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { items.append(URLQueryItem(name: "title", value: NSRegularExpression.escapedPattern(for: query))) }
        return items
    }
}

struct GuideDayRollover {
    static func selection(_ selected: Date, previouslyObserved: Date, now: Date,
                          nowOnly: Bool, calendar: Calendar = .current) -> Date {
        guard !calendar.isDate(previouslyObserved, inSameDayAs: now),
              nowOnly || calendar.isDate(selected, inSameDayAs: previouslyObserved) else { return selected }
        return calendar.startOfDay(for: now)
    }
}

struct GuideClockUpdate {
    let day: Date
    let repositionToNow: Bool
    let refresh: Bool

    init(day: Date, previouslyObserved: Date, now: Date, nowOnly: Bool, afterWake: Bool,
         connected: Bool, calendar: Calendar = .current) {
        self.day = GuideDayRollover.selection(day, previouslyObserved: previouslyObserved,
                                              now: now, nowOnly: nowOnly, calendar: calendar)
        let changed = self.day != day
        let followsToday = nowOnly || calendar.isDate(self.day, inSameDayAs: now)
        repositionToNow = followsToday && (afterWake || changed)
        refresh = afterWake || changed || (connected && followsToday)
    }
}

struct GuideSelectedProgramme {
    let event: Programme
    let serverID: String
    let channelName: String

    static func resolve(selectedID: Int?, live: GuideSelectedProgramme?, liveSelected: Bool,
                        guideServerID: String, events: [Programme], channelNames: [String: String]) -> GuideSelectedProgramme? {
        if liveSelected { return live }
        guard let selectedID else { return nil }
        if let event = events.first(where: { $0.id == selectedID }) {
            return GuideSelectedProgramme(event: event, serverID: guideServerID,
                                          channelName: channelNames[event.channelUuid] ?? "–")
        }
        guard let live, live.serverID == guideServerID, live.event.id == selectedID else { return nil }
        return live
    }
}

enum GuideRecordingStatus: Equatable {
    case scheduled, recording

    init?(state: String?) {
        switch state {
        case "recording", "recordingError": self = .recording
        case "scheduled", "pending", "waiting": self = .scheduled
        default: return nil
        }
    }
}

struct GuideRecordingIndex: Equatable {
    private var byEvent = [String: GuideRecordingStatus]()
    private var byUUID = [String: GuideRecordingStatus]()

    init(entries: [RecordingEntry]) {
        for entry in entries {
            guard let status = GuideRecordingStatus(state: entry.sched_status), !entry.uuid.isEmpty else { continue }
            byUUID[entry.uuid] = status
            if let channel = entry.channel, let broadcast = entry.broadcast, broadcast > 0 {
                let key = "\(channel)/\(broadcast)"
                if byEvent[key] != .recording { byEvent[key] = status }
            }
        }
    }

    func status(for event: Programme) -> GuideRecordingStatus? {
        byEvent["\(event.channelUuid)/\(event.id)"] ?? event.dvrUuid.flatMap { byUUID[$0] }
    }

    static func status(for event: Programme, index: GuideRecordingIndex?) -> GuideRecordingStatus? {
        if let index { return index.status(for: event) }
        guard event.hasRecording else { return nil }
        return GuideRecordingStatus(state: event.dvrState)
    }
}

struct GuideTimeline {
    struct Row: Identifiable {
        let id: String
        let name: String
        let channel: Channel?
        let events: [Programme]
    }

    let day: Date
    let start: Date
    let end: Date
    let rows: [Row]

    private init(day: Date, start: Date, end: Date, rows: [Row]) {
        self.day = day
        self.start = start
        self.end = end
        self.rows = rows
    }

    init(day: Date, events: [Programme], channels: [Channel], calendar: Calendar = .current, now: Date = Date(),
         window: GuideTimelineWindow? = nil) {
        let dayStart = calendar.startOfDay(for: day)
        self.day = dayStart
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
        let lower = window?.start ?? dayStart
        let upper = window?.end ?? dayEnd
        let validEvents = events.filter {
            $0.stop > $0.start && $0.stop > lower.timeIntervalSince1970 && $0.start < upper.timeIntervalSince1970
        }
        let earliest = validEvents.map(\.start).min()
        // Include a programme that began before midnight in full.
        if let window {
            start = window.start
        } else if let earliest, earliest < dayStart.timeIntervalSince1970 {
            let elapsed = earliest - dayStart.timeIntervalSince1970
            start = dayStart.addingTimeInterval(floor(elapsed / 1800) * 1800)
        // TVHeadend can remove finished broadcasts. Trim only the empty leading
        // part of today's guide; retain historical and future-day timelines.
        } else if calendar.isDate(dayStart, inSameDayAs: now),
           validEvents.contains(where: { $0.isCurrent(at: now) }),
           let first = earliest {
            let elapsed = max(0, first - dayStart.timeIntervalSince1970)
            start = dayStart.addingTimeInterval(floor(elapsed / 1800) * 1800)
        } else {
            start = dayStart
        }
        let latest = max(dayEnd.timeIntervalSince1970, validEvents.map(\.stop).max() ?? dayEnd.timeIntervalSince1970)
        end = window?.end ?? dayEnd.addingTimeInterval(ceil((latest - dayEnd.timeIntervalSince1970) / 1800) * 1800)
        let channelsByID = Dictionary(channels.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        let grouped = Dictionary(grouping: validEvents, by: \.channelUuid)
        rows = grouped.map { id, events in
            Row(id: id, name: channelsByID[id]?.name ?? "–", channel: channelsByID[id], events: events.sorted { $0.start < $1.start })
        }.sorted {
            let a = $0.channel?.number.flatMap { $0 > 0 ? $0 : nil }
            let b = $1.channel?.number.flatMap { $0 > 0 ? $0 : nil }
            if let a, let b, a != b { return a < b }
            if (a != nil) != (b != nil) { return a != nil }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    func logosOnly(excluding failedLogos: Set<String>) -> Self {
        Self(day: day, start: start, end: end,
             rows: rows.filter { $0.channel?.hasLogoReference == true && !failedLogos.contains($0.id) })
    }

    func bounds(for event: Programme) -> (offset: TimeInterval, duration: TimeInterval)? {
        let from = max(start.timeIntervalSince1970, event.start)
        let to = min(end.timeIntervalSince1970, event.stop)
        guard to > from else { return nil }
        return (from - start.timeIntervalSince1970, to - from)
    }

    func initialTime(now: Date, visibleDuration: TimeInterval = 4 * 3600, calendar: Calendar = .current) -> Date {
        guard calendar.isDate(day, inSameDayAs: now) else { return start }
        let firstCurrent = rows.lazy.flatMap(\.events)
            .filter { $0.isCurrent(at: now) && now.timeIntervalSince($0.startDate) <= 2 * 3600 }
            .map(\.start).min()
        // Leave room after the current time, including half-hour tick rounding.
        // Very long entries must not push the present beyond the viewport.
        let earliestVisible = now.addingTimeInterval(-max(0, visibleDuration - 3600))
        return firstCurrent.map { max(Date(timeIntervalSince1970: $0), earliestVisible) } ?? max(start, now.addingTimeInterval(-1800))
    }

}

struct GuideTimelineWindow: Equatable {
    let start: Date
    let end: Date

    init(around day: Date, calendar: Calendar = .current) {
        let base = calendar.startOfDay(for: day)
        start = calendar.date(byAdding: .day, value: -1, to: base) ?? base
        end = calendar.date(byAdding: .day, value: 16, to: base) ?? base.addingTimeInterval(16 * 86400)
    }

    func contains(_ day: Date) -> Bool { day >= start && day < end }
}

extension API {
    func guideEvents(query: GuideQuery, language: AppLanguage) async throws -> [Programme] {
        var events = [Programme]()
        while true {
            try Task.checkCancellation()
            let page: GridResponse<Programme> = try await read("epg/events/grid", query: query.items(language: language, offset: events.count))
            events.append(contentsOf: page.entries)
            let total = page.total ?? page.totalCount
            if page.entries.isEmpty || total.map({ events.count >= $0 }) == true || (total == nil && page.entries.count < 500) { return events }
            guard events.count < 100_000 else { throw AppError.message("catalogTooLarge") }
        }
    }

    func guideTags() async throws -> [GuideTag] {
        let response: GridResponse<GuideTag> = try await read("channeltag/list")
        return GuideTag.ordered(response.entries)
    }

    func guideEvent(id: Int, language: AppLanguage) async throws -> Programme? {
        let response: GridResponse<Programme> = try await read("epg/events/load", query: [
            URLQueryItem(name: "eventId", value: String(id)),
            URLQueryItem(name: "lang", value: language == .german ? "deu" : "eng")
        ])
        return response.entries.first { $0.id == id }
    }
}

@MainActor
final class ProgrammeGuideModel: ObservableObject {
    @Published var events = [Programme]() { didSet { cachedTimeline = nil } }
    @Published private(set) var loadedQuery: GuideQuery?
    @Published private(set) var completedRefreshID: UUID?
    @Published var channels = [Channel]() { didSet { cachedTimeline = nil } }
    @Published var tags = [GuideTag]()
    @Published var loading = false
    @Published var error: AppError?
    @Published var actionError: AppError?
    @Published var pending = Set<Int>()
    @Published private(set) var recordingIndex: GuideRecordingIndex?
    private var cachedTimeline: GuideTimeline?
    private var cachedWindow: GuideTimelineWindow?
    private var pages = [Date: [Programme]]()
    private var pageDates = [Date: Date]()
    private var cacheIdentity = ""
    private var lastRefreshID: UUID?
    private let cacheLifetime: TimeInterval
    private let clock: () -> Date

    init(cacheLifetime: TimeInterval = 300, clock: @escaping () -> Date = Date.init) {
        self.cacheLifetime = cacheLifetime
        self.clock = clock
    }

    private func freshPage(for day: Date, at now: Date) -> [Programme]? {
        guard let fetched = pageDates[day], let page = pages[day] else { return nil }
        let age = now.timeIntervalSince(fetched)
        return age >= 0 && age < cacheLifetime ? page : nil
    }

    func timeline(for day: Date, window: GuideTimelineWindow? = nil) -> GuideTimeline {
        if let cachedTimeline, cachedWindow == window, Calendar.current.isDate(cachedTimeline.day, inSameDayAs: day) { return cachedTimeline }
        let result = GuideTimeline(day: day, events: events, channels: channels, window: window)
        cachedTimeline = result
        cachedWindow = window
        return result
    }
    private var revision = UUID()

    func load(api: API, query: GuideQuery, language: AppLanguage, identity: String = "", refreshID: UUID? = nil) async {
        let token = UUID(); revision = token; loading = true; error = nil
        let identity = "\(identity)|\(language.rawValue)|\(query.channel)|\(query.tag)|\(query.title)"
        if cacheIdentity != identity {
            cacheIdentity = identity; pages.removeAll(); pageDates.removeAll(); events = []; loadedQuery = nil; completedRefreshID = nil
            lastRefreshID = nil
        }
        let refresh = refreshID != lastRefreshID
        do {
            let calendar = Calendar.current
            let selectedDay = calendar.startOfDay(for: query.day)
            let selectedEvents: [Programme]
            if !query.nowOnly, !refresh, let cached = freshPage(for: selectedDay, at: clock()) {
                selectedEvents = cached
            } else {
                let found = try await api.guideEvents(query: query, language: language)
                guard token == revision, !Task.isCancelled else { return }
                selectedEvents = found.filter { query.includes($0) }
                if !query.nowOnly {
                    pages[selectedDay] = selectedEvents
                    pageDates[selectedDay] = clock()
                }
            }
            events = selectedEvents
            loadedQuery = query
            lastRefreshID = refreshID
            completedRefreshID = refreshID
            loading = false
            let now = clock()
            let neighbours = [-1, 1].compactMap { calendar.date(byAdding: .day, value: $0, to: selectedDay) }
                .filter { freshPage(for: $0, at: now) == nil }
            await withTaskGroup(of: (Date, [Programme]?).self) { group in
                for adjacent in neighbours {
                    var neighbour = query; neighbour.day = adjacent; neighbour.nowOnly = false
                    group.addTask {
                        do {
                            let found = try await api.guideEvents(query: neighbour, language: language)
                            return (adjacent, found.filter { neighbour.includes($0) })
                        } catch { return (adjacent, nil) }
                    }
                }
                for await (adjacent, found) in group {
                    guard token == revision, !Task.isCancelled else { group.cancelAll(); continue }
                    if let found { pages[adjacent] = found; pageDates[adjacent] = clock() }
                }
            }
        } catch {
            guard token == revision, !Task.isCancelled else { return }
            loading = false; self.error = .wrapping(error)
        }
    }

    func loadFilters(api: API) async throws {
        async let channelResult: [Channel] = api.all("channel/grid")
        async let tagResult: [GuideTag] = api.guideTags()
        let (channels, tags) = try await (channelResult, tagResult)
        self.channels = channels.filter { $0.enabled != false }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.tags = tags
    }

    func refreshRecordingIndex(api: API) async {
        do {
            let entries: [RecordingEntry] = try await api.all("dvr/entry/grid_upcoming")
            guard !Task.isCancelled else { return }
            let index = GuideRecordingIndex(entries: entries)
            if recordingIndex != index { recordingIndex = index }
        } catch {
            // Keep the last successful snapshot if access is temporarily unavailable.
        }
    }

    func schedule(_ event: Programme, api: API, language: AppLanguage, updateLoadedEvents: Bool = true) async -> Programme? {
        guard !pending.contains(event.id), event.stop > Date().timeIntervalSince1970 else { return nil }
        pending.insert(event.id); actionError = nil
        defer { pending.remove(event.id) }
        do {
            guard let fresh = try await api.guideEvent(id: event.id, language: language), fresh.channelUuid == event.channelUuid,
                  fresh.stop > Date().timeIntervalSince1970 else { throw AppError.message("recordingProgrammeEnded") }
            guard !fresh.hasRecording, try await api.activeRecordings(for: fresh).isEmpty else {
                throw AppError.message("guideAlreadyScheduled")
            }
            let profiles = try await api.recordingProfiles().filter(\.usable)
            guard let profile = profiles.first(where: { $0.name.isEmpty }) ?? profiles.first else {
                throw AppError.message("recordingNotConfigured")
            }
            let uuid = try await api.recordProgramme(eventID: fresh.id, profileID: profile.uuid)
            if updateLoadedEvents, let index = events.firstIndex(where: { $0.id == event.id && $0.channelUuid == event.channelUuid }) {
                events[index].dvrUuid = uuid
                events[index].dvrState = "scheduled"
                if let day = loadedQuery.map({ Calendar.current.startOfDay(for: $0.day) }),
                   let pageIndex = pages[day]?.firstIndex(where: { $0.id == event.id && $0.channelUuid == event.channelUuid }) {
                    pages[day]?[pageIndex].dvrUuid = uuid
                    pages[day]?[pageIndex].dvrState = "scheduled"
                }
            }
            var scheduled = fresh
            scheduled.dvrUuid = uuid
            scheduled.dvrState = "scheduled"
            return scheduled
        } catch { actionError = .context("recordingFailed", .wrapping(error)); return nil }
    }
}
