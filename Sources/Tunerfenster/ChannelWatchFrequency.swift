import Foundation

struct ChannelWatchSession {
    private var channel: String?
    private var lastSample: TimeInterval?
    private var watched: TimeInterval = 0
    private var counted = false

    mutating func sample(channel id: String?, playing: Bool, uptime: TimeInterval) -> Bool {
        if channel != id {
            self = Self()
            channel = id
        }
        guard id != nil, playing else { lastSample = nil; return false }
        defer { lastSample = uptime }
        // Polling runs at most a minute apart. A long gap can include sleep or disconnection.
        if let lastSample, (0...75).contains(uptime - lastSample) { watched += uptime - lastSample }
        guard watched >= 15 * 60, !counted else { return false }
        counted = true
        return true
    }
}

struct ChannelWatchVisit: Codable {
    let channel: String
    let date: Date

    static let lifetime: TimeInterval = 30 * 24 * 3600

    static func ranking(_ visits: [Self]) -> [String] {
        let groups = Dictionary(grouping: visits, by: \.channel)
        let ranked = groups.mapValues { visits in
            (count: visits.count, latest: visits.map(\.date).max() ?? .distantPast)
        }.sorted { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
            if lhs.value.latest != rhs.value.latest { return lhs.value.latest > rhs.value.latest }
            return lhs.key < rhs.key
        }
        return ranked.prefix(6).map(\.key)
    }
}

extension SelectionStore {
    func channelVisits(scope: String) -> [ChannelWatchVisit] {
        guard let data = defaults.data(forKey: "channelVisitsV1." + scope) else { return [] }
        return (try? JSONDecoder().decode([ChannelWatchVisit].self, from: data)) ?? []
    }

    func saveChannelVisits(_ visits: [ChannelWatchVisit], scope: String) {
        if let data = try? JSONEncoder().encode(visits) { defaults.set(data, forKey: "channelVisitsV1." + scope) }
    }
}
