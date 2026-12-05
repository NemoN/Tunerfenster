import Foundation

struct StreamingProfile: Equatable, Identifiable {
    static let remoteDefaultName = "h264-nvenc"
    struct Entry: Decodable {
        let key: String
        let val: String
    }

    let id: String
    let name: String
    let http: Bool
    let htsp: Bool

    var availableForRemote: Bool { http && name.caseInsensitiveCompare("pass") != .orderedSame }

    static func remoteSelection(id: String?, from profiles: [Self]) -> Self? {
        let available = profiles.filter(\.availableForRemote)
        if let id { return available.first { $0.id == id } }
        return available.first { $0.name == remoteDefaultName }
    }

    static func merge(http: [Entry], htsp: [Entry]) -> [Self] {
        let httpIDs = Set(http.map(\.key)), htspIDs = Set(htsp.map(\.key))
        return Dictionary(grouping: http + htsp, by: \.key).compactMap { id, entries in
            guard !id.isEmpty, let name = entries.first?.val else { return nil }
            return Self(id: id, name: name, http: httpIDs.contains(id), htsp: htspIDs.contains(id))
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
