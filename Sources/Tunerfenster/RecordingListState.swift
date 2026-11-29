import SwiftUI
import AppKit

struct RecordingListPreferences {
    static let foldersKey = "recordingExpandedFoldersV1"
    var defaults: UserDefaults = .standard

    var expandedFolders: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.foldersKey) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: Self.foldersKey) }
    }
}

struct FleetRecordingFolderPreferences {
    private static func prefix(_ serverID: String) -> String { "server/\(serverID.utf8.count):\(serverID)/" }
    private static let marker = "__state_initialized__"

    static func folders(for serverID: String, in stored: Set<String>) -> Set<String> {
        let key = prefix(serverID)
        guard stored.contains(key + marker) else {
            return Set(stored.filter { !$0.hasPrefix("server/") })
        }
        return Set(stored.filter { $0.hasPrefix(key) && $0 != key + marker }.map { String($0.dropFirst(key.count)) })
    }

    static func replacing(_ folders: Set<String>, for serverID: String, in stored: Set<String>) -> Set<String> {
        let key = prefix(serverID)
        return stored.filter { !$0.hasPrefix(key) }.union([key + marker]).union(folders.map { key + $0 })
    }
}

struct RecordingSelectionPreferences {
    static let key = "recordingSelectionV1"
    var defaults: UserDefaults = .standard

    func load(scope: String) -> String? {
        guard let id = (defaults.dictionary(forKey: Self.key) as? [String: String])?[scope],
              RecordingProgressOutbox.validUUID(id) else { return nil }
        return id
    }

    func save(_ id: String?, scope: String) {
        var values = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        values[scope] = id.flatMap { RecordingProgressOutbox.validUUID($0) ? $0 : nil }
        defaults.set(values, forKey: Self.key)
    }
}
