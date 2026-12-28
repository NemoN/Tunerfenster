import Foundation

struct GuideTag: Decodable, Identifiable, Equatable, Sendable {
    let key: String
    let val: String
    var id: String { key }

    var displayName: String { isFavorites ? L10n.text("favorites") : val }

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
    var localChannels: Set<String>? = nil
    var dayCount = 1

    private func dayBounds(calendar: Calendar) -> Range<TimeInterval> {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: min(7, max(1, dayCount)), to: start) ?? start.addingTimeInterval(86400)
        return start.timeIntervalSince1970..<end.timeIntervalSince1970
    }

    func eventFilter(calendar: Calendar = .current) -> (Programme) -> Bool {
        let bounds = nowOnly ? nil : dayBounds(calendar: calendar)
        return { event in
            guard localChannels?.contains(event.channelUuid) != false,
                  event.stop > event.start, channel.isEmpty || event.channelUuid == channel else { return false }
            guard let bounds else { return true }
            return event.stop > bounds.lowerBound && event.start < bounds.upperBound
        }
    }

    func items(language: AppLanguage, offset: Int, calendar: Calendar = .current) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "lang", value: language.guideCode),
                     URLQueryItem(name: "sort", value: "start"), URLQueryItem(name: "dir", value: "ASC"),
                     URLQueryItem(name: "start", value: String(offset)), URLQueryItem(name: "limit", value: "500")]
        if nowOnly {
            items.append(URLQueryItem(name: "mode", value: "now"))
        } else { items.append(Self.timeFilter(dayBounds(calendar: calendar))) }
        if !channel.isEmpty { items.append(URLQueryItem(name: "channel", value: channel)) }
        if !tag.isEmpty && !tag.hasPrefix("local-") { items.append(URLQueryItem(name: "channelTag", value: tag)) }
        let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { items.append(URLQueryItem(name: "title", value: NSRegularExpression.escapedPattern(for: query))) }
        return items
    }

    static func timeFilter(_ bounds: Range<TimeInterval>) -> URLQueryItem {
        let filter = #"[{"field":"stop","type":"numeric","comparison":"gt","value":\#(Int(bounds.lowerBound))},{"field":"start","type":"numeric","comparison":"lt","value":\#(Int(bounds.upperBound))}]"#
        return URLQueryItem(name: "filter", value: filter)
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
    private enum EventKey: Hashable {
        case broadcast(channel: String, id: Int)
        case recording(channel: String, uuid: String)
        case airtime(channel: String, start: TimeInterval, stop: TimeInterval)
    }

    private var byEvent = [EventKey: GuideRecordingStatus]()
    private var byUUID = [String: GuideRecordingStatus]()
    private var linkedRules = [EventKey: Set<String>]()

    init(recordings: [SavedRecording]) {
        self.init(entries: recordings.compactMap { item in
            guard GuideRecordingStatus(state: item.sched_status) != nil else { return nil }
            return RecordingEntry(uuid: item.id, channel: item.channel, broadcast: item.broadcast, sched_status: item.sched_status,
                                  start: item.start, stop: item.stop, autorec: item.autorec)
        })
    }

    init(entries: [RecordingEntry]) {
        for entry in entries {
            guard let status = GuideRecordingStatus(state: entry.sched_status), !entry.uuid.isEmpty else { continue }
            byUUID[entry.uuid] = status
            guard let channel = entry.channel, !channel.isEmpty else { continue }
            if (entry.broadcast ?? 0) == 0, let ruleID = entry.autorec, !ruleID.isEmpty {
                linkedRules[.recording(channel: channel, uuid: entry.uuid), default: []].insert(ruleID)
            }
            let key: EventKey
            if let broadcast = entry.broadcast, broadcast > 0 {
                key = .broadcast(channel: channel, id: broadcast)
            } else if let start = entry.start, let stop = entry.stop, stop > start {
                // A timer can lose its EPG link. Match the scheduled times, which exclude DVR padding.
                key = .airtime(channel: channel, start: start, stop: stop)
            } else { continue }
            if let ruleID = entry.autorec, !ruleID.isEmpty { linkedRules[key, default: []].insert(ruleID) }
            if byEvent[key] != .recording { byEvent[key] = status }
        }
    }

    func autoTimerIDs(for event: Programme) -> Set<String> {
        let broadcast = linkedRules[.broadcast(channel: event.channelUuid, id: event.id)] ?? []
        let byTime = linkedRules[.airtime(channel: event.channelUuid, start: event.start, stop: event.stop)] ?? []
        let byRecording = event.dvrUuid.flatMap { linkedRules[.recording(channel: event.channelUuid, uuid: $0)] } ?? []
        return broadcast.union(byTime).union(byRecording)
    }

    func status(for event: Programme) -> GuideRecordingStatus? {
        byEvent[.broadcast(channel: event.channelUuid, id: event.id)]
            ?? event.dvrUuid.flatMap { byUUID[$0] }
            ?? byEvent[.airtime(channel: event.channelUuid, start: event.start, stop: event.stop)]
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

    func sorted(by library: ChannelLibrary) -> Self {
        guard !library.order.isEmpty else { return self }
        let indices = Dictionary(library.order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return .init(day: day, start: start, end: end, rows: rows.sorted {
            (indices[$0.id] ?? Int.max) < (indices[$1.id] ?? Int.max)
        })
    }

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
            URLQueryItem(name: "lang", value: language.guideCode)
        ])
        return response.entries.first { $0.id == id }
    }

    func alternativeAirings(for event: Programme, language: AppLanguage) async throws -> [Programme] {
        let response: GridResponse<Programme> = try await read("epg/events/alternative", query: [
            URLQueryItem(name: "eventId", value: String(event.id)),
            URLQueryItem(name: "lang", value: language.guideCode)
        ])
        let now = Date().timeIntervalSince1970
        var seen = Set([event.id])
        return response.entries.filter {
            $0.id > 0 && !$0.channelUuid.isEmpty && $0.start > now && $0.stop > $0.start && seen.insert($0.id).inserted
        }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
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
    private var cachedChannels: Set<String>?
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

    func eventCount(for query: GuideQuery) -> Int {
        if loadedQuery == query { return events.count }
        return events.lazy.filter(query.eventFilter()).count
    }

    func timeline(for day: Date, window: GuideTimelineWindow? = nil) -> GuideTimeline {
        if let cachedTimeline, cachedWindow == window, Calendar.current.isDate(cachedTimeline.day, inSameDayAs: day) { return cachedTimeline }
        let result = GuideTimeline(day: day, events: events, channels: channels, window: window)
        cachedTimeline = result
        cachedWindow = window
        return result
    }
    private var revision = UUID()

    func load(api: API, query: GuideQuery, language: AppLanguage, identity: String = "", refreshID: UUID? = nil,
              archive: GuideDayArchive? = nil) async {
        let token = UUID(); revision = token; loading = true; error = nil
        let identity = "\(identity)|\(language.rawValue)|\(query.channel)|\(query.tag)|\(query.title)|\(query.dayCount)"
        if cacheIdentity != identity || query.localChannels != cachedChannels {
            cachedChannels = query.localChannels
            cacheIdentity = identity; pages.removeAll(); pageDates.removeAll(); events = []; loadedQuery = nil; completedRefreshID = nil
            lastRefreshID = nil
        }
        let refresh = refreshID != lastRefreshID
        do {
            let calendar = Calendar.current
            let selectedDay = calendar.startOfDay(for: query.day)
            let selectedEvents: [Programme]
            if !query.nowOnly, !refresh, !(archive != nil && calendar.isDate(selectedDay, inSameDayAs: clock())), let cached = freshPage(for: selectedDay, at: clock()) {
                selectedEvents = cached
            } else {
                let found = try await api.guideEvents(query: query, language: language)
                guard token == revision, !Task.isCancelled else { return }
                let fresh = found.filter(query.eventFilter(calendar: calendar))
                if let archive, let scope = SelectionStore.scope(for: api.connection) {
                    selectedEvents = await archive.merge(fresh, query: query, scope: api.serverID + "\n" + scope,
                                                         language: language, now: clock(), calendar: calendar)
                    guard token == revision, !Task.isCancelled else { return }
                } else { selectedEvents = fresh }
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
            guard query.dayCount == 1 else { return }
            let neighbours = [-1, 1].compactMap { calendar.date(byAdding: .day, value: $0, to: selectedDay) }
                .filter { freshPage(for: $0, at: now) == nil }
            await withTaskGroup(of: (Date, [Programme]?).self) { group in
                for adjacent in neighbours {
                    var neighbour = query; neighbour.day = adjacent; neighbour.nowOnly = false
                    group.addTask {
                        do {
                            let found = try await api.guideEvents(query: neighbour, language: language)
                            return (adjacent, found.filter(neighbour.eventFilter(calendar: calendar)))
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

    private var indexRequest = UUID()

    func refreshRecordingIndex(api: API) async {
        let request = UUID()
        indexRequest = request
        do {
            let entries: [RecordingEntry] = try await api.all("dvr/entry/grid_upcoming")
            guard !Task.isCancelled, request == indexRequest else { return }
            let index = GuideRecordingIndex(entries: entries)
            if recordingIndex != index { recordingIndex = index }
        } catch {
            // Keep the last successful snapshot if access is temporarily unavailable.
        }
    }

    func schedule(_ event: Programme, api: API, language: AppLanguage, updateLoadedEvents: Bool = true,
                  options: RecordingOptions? = nil) async -> Programme? {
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
            let profile = if let options { profiles.first { $0.uuid == options.profileID } }
                          else { api.recordingDefaults.preferred(profiles) }
            guard let profile else {
                throw AppError.message("recordingNotConfigured")
            }
            let uuid = try await api.recordProgramme(fresh, options: options ?? api.recordingDefaults.options(profile, startsNow: fresh.isCurrent(at: Date())), language: language)
            var scheduled = fresh
            scheduled.dvrUuid = uuid
            scheduled.dvrState = "scheduled"
            if updateLoadedEvents { updateRecordingState(scheduled) }
            return scheduled
        } catch { actionError = .context("recordingFailed", .wrapping(error)); return nil }
    }

    func cancelSchedule(_ event: Programme, api: API, updateLoadedEvents: Bool = true) async -> Programme? {
        guard pending.insert(event.id).inserted else { return nil }
        actionError = nil
        defer { pending.remove(event.id) }
        do {
            try await api.cancelPlannedRecording(for: event)
            var updated = event
            updated.dvrState = nil
            updated.dvrUuid = nil
            if updateLoadedEvents { updateRecordingState(updated) }
            return updated
        } catch { actionError = .wrapping(error); return nil }
    }

    private func updateRecordingState(_ event: Programme) {
        func update(_ entries: inout [Programme]) {
            guard let i = entries.firstIndex(where: { $0.id == event.id && $0.channelUuid == event.channelUuid }) else { return }
            entries[i].dvrUuid = event.dvrUuid
            entries[i].dvrState = event.dvrState
        }
        update(&events)
        for day in Array(pages.keys) { update(&pages[day, default: []]) }
    }

}
