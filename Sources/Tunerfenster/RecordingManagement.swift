import Foundation

struct AutoRecordingRule: Decodable, Equatable, Identifiable, Sendable {
    let uuid: String
    var enabled: Bool? = nil
    var title: String? = nil
    var channel: String? = nil
    var comment: String? = nil
    var id: String { uuid }
}

private struct RecordingManagementResponse: Decodable {}

extension API {
    func plannedRecordings() async throws -> [SavedRecording] {
        let entries: [SavedRecording] = try await all("dvr/entry/grid_upcoming")
        return entries.sorted {
            let a = $0.start ?? .greatestFiniteMagnitude, b = $1.start ?? .greatestFiniteMagnitude
            return a == b ? $0.id < $1.id : a < b
        }
    }
    func failedRecordings() async throws -> [SavedRecording] {
        let entries: [SavedRecording] = try await all("dvr/entry/grid_failed")
        return entries.sorted {
            let a = $0.start ?? 0, b = $1.start ?? 0
            return a == b ? $0.id < $1.id : a > b
        }
    }
    func autoRecordingRules() async throws -> [AutoRecordingRule] {
        let entries: [AutoRecordingRule] = try await all("dvr/autorec/grid")
        return entries.sorted {
            let order = ($0.title ?? "").localizedStandardCompare($1.title ?? "")
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
    func savePlannedRecording(id: String, start: Date, stop: Date) async throws {
        guard RecordingProgressOutbox.validUUID(id), stop > start, start > Date() else { throw AppError.message("plannedRecordingChanged") }
        let entries = try await plannedRecordings()
        guard let current = entries.first(where: { $0.id == id }), current.sched_status == "scheduled",
              (current.start ?? 0) > Date().timeIntervalSince1970 else { throw AppError.message("plannedRecordingChanged") }
        let node: [String: Any] = ["uuid": id, "start": Int(start.timeIntervalSince1970), "stop": Int(stop.timeIntervalSince1970)]
        let data = try JSONSerialization.data(withJSONObject: node)
        let _: RecordingManagementResponse = try await post("idnode/save", form: [.init(name: "node", value: String(decoding: data, as: UTF8.self))])
    }
    func cancelPlannedRecording(id: String) async throws {
        guard RecordingProgressOutbox.validUUID(id) else { throw AppError.message("plannedRecordingChanged") }
        let entries = try await plannedRecordings()
        guard let current = entries.first(where: { $0.id == id }), current.sched_status == "scheduled",
              (current.start ?? 0) > Date().timeIntervalSince1970 else { throw AppError.message("plannedRecordingChanged") }
        let _: RecordingManagementResponse = try await post("dvr/entry/cancel", form: [.init(name: "uuid", value: id)])
    }
    func saveAutoRecordingRule(id: String, title: String, channel: String, enabled: Bool) async throws {
        guard RecordingProgressOutbox.validUUID(id), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AppError.message("ruleInvalid") }
        let rules = try await autoRecordingRules()
        guard rules.contains(where: { $0.id == id }) else { throw AppError.message("ruleChanged") }
        let node: [String: Any] = ["uuid": id, "title": title, "channel": channel, "enabled": enabled]
        let data = try JSONSerialization.data(withJSONObject: node)
        let _: RecordingManagementResponse = try await post("idnode/save", form: [.init(name: "node", value: String(decoding: data, as: UTF8.self))])
    }
    func createAutoRecordingRule(title: String, channel: String) async throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw AppError.message("ruleInvalid") }
        let profiles = try await recordingProfiles().filter(\.usable)
        guard let profile = profiles.first(where: { $0.name.isEmpty }) ?? profiles.first else { throw AppError.message("recordingNotConfigured") }
        let conf: [String: Any] = ["title": NSRegularExpression.escapedPattern(for: clean), "channel": channel, "enabled": true]
        let data = try JSONSerialization.data(withJSONObject: conf)
        let _: RecordingManagementResponse = try await post("dvr/autorec/create", form: [
            .init(name: "conf", value: String(decoding: data, as: UTF8.self)), .init(name: "config_uuid", value: profile.uuid)
        ])
    }
}

@MainActor
final class RecordingManagementModel: ObservableObject {
    struct Group: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let recordings: [SavedRecording]
        let rules: [AutoRecordingRule]
        let channels: [Channel]
        let error: String?
    }
    @Published private(set) var groups = [Group]()
    @Published private(set) var loadedSection: RecordingManagementSection?
    @Published var loading = false
    @Published var error: AppError?
    private var generation = UUID()

    func refresh(sources: [RecordingServerSource], section: RecordingManagementSection, background: Bool = false) async {
        guard !background || !loading else { return }
        let token = UUID(); generation = token
        if !background || groups.isEmpty { loading = true }
        if !background { error = nil }
        let offline = L10n.text("managementDisconnected")
        let results = await withTaskGroup(of: Group.self, returning: [Group].self) { tasks in
            for source in sources {
                tasks.addTask {
                    guard let api = source.api else {
                        return Group(id: source.id, name: source.name, recordings: [], rules: [], channels: [], error: offline)
                    }
                    do {
                        switch section {
                        case .planned:
                            return Group(id: source.id, name: source.name, recordings: try await api.plannedRecordings(), rules: [], channels: [], error: nil)
                        case .failed:
                            return Group(id: source.id, name: source.name, recordings: try await api.failedRecordings(), rules: [], channels: [], error: nil)
                        case .rules:
                            let rules = try await api.autoRecordingRules()
                            do {
                                let channels: [Channel] = try await api.all("channel/grid")
                                let available = channels.filter { $0.enabled != false }.sorted {
                                    let order = $0.name.localizedStandardCompare($1.name)
                                    return order == .orderedSame ? $0.uuid < $1.uuid : order == .orderedAscending
                                }
                                return Group(id: source.id, name: source.name, recordings: [], rules: rules,
                                             channels: available, error: nil)
                            } catch {
                                return Group(id: source.id, name: source.name, recordings: [], rules: rules,
                                             channels: [], error: AppError.wrapping(error).localizedDescription)
                            }
                        }
                    } catch {
                        return Group(id: source.id, name: source.name, recordings: [], rules: [], channels: [], error: AppError.wrapping(error).localizedDescription)
                    }
                }
            }
            var result = [Group]()
            for await group in tasks { result.append(group) }
            return result
        }
        guard token == generation, !Task.isCancelled else { return }
        let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        let next = sources.compactMap { byID[$0.id] }
        if groups != next { groups = next }
        if loadedSection != section { loadedSection = section }
        if loading { loading = false }
    }

    func perform(sources: [RecordingServerSource], section: RecordingManagementSection,
                 action: () async throws -> Void) async -> Bool {
        let token = UUID(); generation = token
        loading = true; error = nil
        do {
            try await action()
            if token == generation { await refresh(sources: sources, section: section) }
            return true
        } catch {
            if token == generation { loading = false; self.error = .wrapping(error) }
            return false
        }
    }
}

enum RecordingManagementSection: String, CaseIterable, Identifiable {
    case planned, rules, failed
    var id: String { rawValue }
    var title: String { L10n.text("management_" + rawValue) }
}

enum RecordingWorkspaceSection: String, CaseIterable, Identifiable {
    case recordings, planned, failed, rules
    var id: String { rawValue }
    var title: String {
        L10n.text(self == .recordings ? "recordingsMode" : self == .rules ? "management_autoTimers" : "management_" + rawValue)
    }
    var managementSection: RecordingManagementSection? {
        switch self {
        case .recordings: nil
        case .planned: .planned
        case .failed: .failed
        case .rules: .rules
        }
    }
}

enum RecordingServerFilter: Hashable {
    case all
    case server(String)

    func includes(_ id: String) -> Bool {
        switch self {
        case .all: true
        case .server(let selected): selected == id
        }
    }
}

struct RecordingServerItemID: Hashable {
    let serverID: String
    let itemID: String
}
