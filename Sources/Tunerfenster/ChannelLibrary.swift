import Foundation

struct ChannelLibrary: Codable, Equatable {
    struct Group: Codable, Identifiable, Equatable {
        var id = "local-" + UUID().uuidString
        var name: String
        var members = Set<String>()
    }

    struct Layout: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var assignments: [String: String]
        var columns: Int
    }

    var groups = [Group]()
    var order = [String]()
    var hidden = Set<String>()
    var preferHD = false
    var layouts = [Layout]()
    var tags: [GuideTag] { groups.map { GuideTag(key: $0.id, val: "★ " + $0.name) } }

    static func key(_ server: String) -> String { "localChannels." + server }

    static func read(server: String, from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key(server)),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return value
    }

    static func variant(_ channel: Channel) -> (name: String, rank: Int) {
        let parts = channel.name.uppercased().split(whereSeparator: { $0 == " " || $0 == "_" || $0 == "-" })
        let labels = ["SD": 0, "HD": 1, "FHD": 2, "UHD": 3, "4K": 3]
        let rank = parts.compactMap { labels[String($0)] }.max() ?? 0
        let name = parts.filter { labels[String($0)] == nil }.joined(separator: " ")
        return (name.isEmpty ? channel.name : name, rank)
    }

    func sorted(_ rows: [TVChannelRow], group: String = "") -> [TVChannelRow] {
        let members = groups.first { $0.id == group }?.members
        let visible = rows.filter { !hidden.contains($0.id) && members?.contains($0.id) != false }
        let indices = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let arranged = indices.isEmpty ? visible : visible.sorted { (indices[$0.id] ?? Int.max) < (indices[$1.id] ?? Int.max) }
        guard preferHD else { return arranged }
        let variants = Dictionary(grouping: arranged) { Self.variant($0.channel).name }
        var seen = Set<String>()
        return arranged.compactMap { row in
            let key = Self.variant(row.channel).name
            guard seen.insert(key).inserted else { return nil }
            return variants[key]?.max { Self.variant($0.channel).rank < Self.variant($1.channel).rank }
        }
    }
}
