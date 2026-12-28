import Foundation
import Combine

/// Each server owns its browsing state for the lifetime of the app.
@MainActor
final class GuideSession: ObservableObject {
    struct Position {
        let navigationID: UUID
        let time: Date
        let followsNow: Bool
        let channel: String
        let row: Int
        let fraction: CGFloat
    }

    @Published var day = Calendar.current.startOfDay(for: Date())
    @Published var channel = ""
    @Published var tag = ""
    @Published var search = ""
    @Published var nowOnly = false
    @Published var selectedID: Int?
    @Published var navigation = GuideNavigation(target: Date(), isToday: true)
    var lastObservedDay = Calendar.current.startOfDay(for: Date())
    var position: Position?
    var manualSelection = false

    static func shouldRefresh(since inactive: Date?, now: Date) -> Bool {
        guard let inactive else { return false }
        return now.timeIntervalSince(inactive) >= 600
    }

    func returnToNow(_ date: Date) {
        day = Calendar.current.startOfDay(for: date)
        lastObservedDay = day
        selectedID = nil
        manualSelection = false
        navigation = GuideNavigation(target: date, isToday: true)
    }
}

/// Only the current local day is retained. A fresh reply owns the present and
/// future, including cancellations. TVHeadend may have purged earlier events.
actor GuideDayArchive {
    static let shared = GuideDayArchive()
    let directory: URL
    private var cleanedDay: Date?

    init(directory: URL = URL.cachesDirectory.appendingPathComponent("Tunerfenster/GuideDays", isDirectory: true)) {
        self.directory = directory
    }

    func merge(_ incoming: [Programme], query: GuideQuery, scope: String, language: AppLanguage,
               now: Date, calendar: Calendar = .current) -> [Programme] {
        let today = calendar.startOfDay(for: now)
        guard !query.nowOnly, !scope.isEmpty else { return incoming }
        if query.dayCount > 1 {
            guard let end = calendar.date(byAdding: .day, value: query.dayCount, to: calendar.startOfDay(for: query.day)),
                  query.day < end, calendar.startOfDay(for: query.day) <= today, today < end else { return incoming }
            var single = query
            single.dayCount = 1
            single.day = today
            let belongs = single.eventFilter(calendar: calendar)
            let merged = merge(incoming.filter(belongs), query: single, scope: scope, language: language, now: now, calendar: calendar)
            return (merged + incoming.filter { !belongs($0) }).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        }
        guard calendar.isDate(query.day, inSameDayAs: now) else { return incoming }
        let manager = FileManager.default
        let prefix = String(Int(today.timeIntervalSince1970)) + "-"
        if cleanedDay != today {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
            for url in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
                where url.pathExtension == "epg" && !url.lastPathComponent.hasPrefix(prefix) {
                try? manager.removeItem(at: url)
            }
            cleanedDay = today
        }
        let tag = query.tag.hasPrefix("local-") ? "" : query.tag
        let key = SettingsArchive.digest(Data((scope + "\n" + language.rawValue + "\n" + tag).utf8))
        let file = directory.appendingPathComponent(prefix + key + ".epg")
        let old = (try? JSONDecoder().decode([Programme].self, from: Data(contentsOf: file))) ?? []
        let term = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let accepts = query.eventFilter(calendar: calendar)
        let visible: (Programme) -> Bool = { accepts($0) && (term.isEmpty || $0.title?.localizedStandardContains(term) == true) }
        let ids = Set(incoming.map(\.id))
        let current = now.timeIntervalSince1970
        let retained = old.filter { !ids.contains($0.id) && ($0.stop <= current || !visible($0)) }
        var snapshot = retained
        for var event in incoming {
            // Artwork URLs may contain temporary tickets. DVR state is transient.
            event.image = nil
            event.imageStill = nil
            event.imageBackdrop = nil
            event.imagePoster = nil
            event.dvrUuid = nil
            event.dvrState = nil
            snapshot.append(event)
        }
        if snapshot != old, let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: file, options: .atomic)
        }
        let past = retained.filter { $0.stop <= current && visible($0) }
        return past.isEmpty ? incoming : (past + incoming).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}
