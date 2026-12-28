import Foundation

struct AutoRecordingRule: Decodable, Equatable, Identifiable, Sendable {
    let uuid: String
    var enabled: Bool? = nil
    var title: String? = nil
    var channel: String? = nil
    var tag: String? = nil
    var comment: String? = nil
    var name: String?
    var serieslink: String?
    var brand: String?
    var season: String?
    var fulltext: Bool?
    var mergetext: Bool?
    var btype: Int?
    var record: Int?
    var config_name: String?
    var start_extra: Int?
    var stop_extra: Int?
    var content_type: Int?
    var cat1: String?
    var cat2: String?
    var cat3: String?
    var star_rating: Int?
    var minyear: Int?
    var maxyear: Int?
    var minseason: Int?
    var maxseason: Int?
    var minduration: Int?
    var maxduration: Int?
    var weekdays: [Int]?
    var start: String?
    var start_window: String?
    var selectedWeekdays: Set<Int> { Set(weekdays ?? Array(1...7)) }
    var timeWindow: AutoTimerTimeWindow {
        get { .init(start: start, end: start_window) }
        set { (start, start_window) = newValue.serverBounds }
    }
    var id: String { uuid }
    var displayTitle: String {
        if let name, !name.isEmpty { return name }
        guard let title, !title.isEmpty else { return L10n.text("ruleUntitled") }
        return title
    }
}

/// A nil field leaves the server value alone. An empty channel or tag clears that filter.
struct AutoRecordingRuleEdits: Equatable {
    var title: String?
    var channel: String?
    var tag: String?
    var enabled: Bool?
    var weekdays: Set<Int>?
    var timeWindow: AutoTimerTimeWindow?
    var duplicateMode: Int?
    var profileID: String?
    var preRoll: Int?
    var postRoll: Int?
    var broadcastType: Int?
    var fullText: Bool?

    var literalTitlePattern: String {
        NSRegularExpression.escapedPattern(for: (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func previewRule(basedOn saved: AutoRecordingRule?) -> AutoRecordingRule {
        var draft = saved ?? AutoRecordingRule(uuid: "")
        draft.title = saved == nil ? literalTitlePattern : title ?? draft.title
        if let channel { draft.channel = channel }
        if let tag { draft.tag = tag }
        if let weekdays { draft.weekdays = weekdays.sorted() }
        if let timeWindow { draft.timeWindow = timeWindow }
        if let broadcastType { draft.btype = broadcastType }
        if let fullText { draft.fulltext = fullText }
        return draft
    }

    func pending(on rule: AutoRecordingRule) -> Self {
        Self(title: title == (rule.title ?? "") ? nil : title,
             channel: channel == (rule.channel ?? "") ? nil : channel,
             tag: tag == (rule.tag ?? "") ? nil : tag,
             enabled: enabled == (rule.enabled != false) ? nil : enabled,
             weekdays: weekdays == rule.selectedWeekdays ? nil : weekdays,
             timeWindow: timeWindow == rule.timeWindow ? nil : timeWindow,
             duplicateMode: duplicateMode == rule.record ? nil : duplicateMode,
             profileID: profileID == rule.config_name ? nil : profileID,
             preRoll: preRoll == rule.start_extra ? nil : preRoll,
             postRoll: postRoll == rule.stop_extra ? nil : postRoll,
             broadcastType: broadcastType == rule.btype ? nil : broadcastType,
             fullText: fullText == rule.fulltext ? nil : fullText)
    }

    func writeSchedule(to node: inout [String: Any]) throws {
        node["record"] = duplicateMode
        node["start_extra"] = preRoll
        node["stop_extra"] = postRoll
        node["btype"] = broadcastType
        node["fulltext"] = fullText
        if let weekdays {
            guard !weekdays.isEmpty, weekdays.isSubset(of: 1...7) else { throw AppError.message("ruleChooseWeekday") }
            node["weekdays"] = weekdays.sorted()
        }
        if let timeWindow {
            if case let .between(start, end) = timeWindow, !(0..<1440).contains(start) || !(0..<1440).contains(end) {
                throw AppError.message("ruleInvalidWindow")
            }
            (node["start"], node["start_window"]) = timeWindow.serverBounds
        }
    }
}

struct AutoTimerChannelOptions: Equatable, Sendable {
    let channels: [Channel]
    let tags: [GuideTag]
    var tagError: AppError?

    static func load(from api: API) async throws -> Self {
        let channels: [Channel] = try await api.all("channel/grid")
        let available = channels.filter { $0.enabled != false }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.uuid < $1.uuid : order == .orderedAscending
        }
        do { return Self(channels: available, tags: try await api.guideTags()) }
        catch { return Self(channels: available, tags: [], tagError: AppError.wrapping(error)) }
    }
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
        let entries: [RecordingEntry] = try await all("dvr/entry/grid_upcoming")
        guard let entry = entries.first(where: { $0.uuid == id }) else { throw AppError.message("plannedRecordingChanged") }
        try await cancelFutureEntry(entry)
    }

    func cancelPlannedRecording(for event: Programme) async throws {
        let entries: [RecordingEntry] = try await all("dvr/entry/grid_upcoming")
        let matches = entries.filter { entry in
            guard entry.channel == nil || entry.channel == event.channelUuid else { return false }
            if let broadcast = entry.broadcast, broadcast > 0 {
                return broadcast == event.id && (entry.channel == event.channelUuid || entry.uuid == event.dvrUuid)
            }
            return entry.uuid == event.dvrUuid ||
                (entry.channel == event.channelUuid && entry.start == event.start && entry.stop == event.stop)
        }
        let entry: RecordingEntry?
        if let uuid = event.dvrUuid, !uuid.isEmpty { entry = matches.first { $0.uuid == uuid } }
        else { entry = matches.count == 1 ? matches.first : nil }
        guard let entry else { throw AppError.message("plannedRecordingChanged") }
        try await cancelFutureEntry(entry)
    }

    private func cancelFutureEntry(_ entry: RecordingEntry) async throws {
        guard RecordingProgressOutbox.validUUID(entry.uuid), entry.sched_status == "scheduled",
              (entry.start ?? 0) > Date().timeIntervalSince1970 else { throw AppError.message("plannedRecordingChanged") }
        let _: RecordingManagementResponse = try await post("dvr/entry/cancel", form: [.init(name: "uuid", value: entry.uuid)])
    }
    private func existingAutoRecordingRule(id: String) async throws -> AutoRecordingRule {
        guard RecordingProgressOutbox.validUUID(id),
              let rule = try await autoRecordingRules().first(where: { $0.id == id }) else { throw AppError.message("ruleChanged") }
        return rule
    }

    func saveAutoRecordingRule(id: String, edits: AutoRecordingRuleEdits) async throws {
        if let title = edits.title, title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppError.message("ruleInvalid")
        }
        let current = try await existingAutoRecordingRule(id: id)
        let changes = edits.pending(on: current)
        guard changes != AutoRecordingRuleEdits() else { return }
        var node: [String: Any] = ["uuid": id]
        node["title"] = changes.title
        node["channel"] = changes.channel
        node["tag"] = changes.tag
        node["enabled"] = changes.enabled
        if let id = changes.profileID { node["config_name"] = try await autoTimerProfile(id: id).uuid }
        try changes.writeSchedule(to: &node)
        let data = try JSONSerialization.data(withJSONObject: node)
        let _: RecordingManagementResponse = try await post("idnode/save", form: [.init(name: "node", value: String(decoding: data, as: UTF8.self))])
        let saved = try await existingAutoRecordingRule(id: id)
        guard changes.pending(on: saved) == AutoRecordingRuleEdits() else { throw AppError.message("ruleSaveUnconfirmed") }
    }

    func deleteAutoRecordingRule(id: String) async throws {
        _ = try await existingAutoRecordingRule(id: id)
        let _: RecordingManagementResponse = try await post("idnode/delete", form: [.init(name: "uuid", value: id)])
        guard try await !autoRecordingRules().contains(where: { $0.id == id }) else { throw AppError.message("ruleDeleteUnconfirmed") }
    }

    func createAutoRecordingRule(_ edits: AutoRecordingRuleEdits) async throws {
        let pattern = edits.literalTitlePattern
        guard !pattern.isEmpty else { throw AppError.message("ruleInvalid") }
        var edits = edits
        if edits.preRoll == nil { edits.preRoll = recordingDefaults.before.map { $0 == 0 ? -2 : $0 } }
        if edits.postRoll == nil { edits.postRoll = recordingDefaults.after.map { $0 == 0 ? -2 : $0 } }
        let profile = try await autoTimerProfile(id: edits.profileID)
        var conf: [String: Any] = ["title": pattern, "channel": edits.channel ?? "",
                                   "tag": edits.tag ?? "", "enabled": true, "config_uuid": profile.uuid]
        try edits.writeSchedule(to: &conf)
        let data = try JSONSerialization.data(withJSONObject: conf)
        let _: RecordingManagementResponse = try await post("dvr/autorec/create", form: [
            .init(name: "conf", value: String(decoding: data, as: UTF8.self))
        ])
    }

    private func autoTimerProfile(id: String?) async throws -> RecordingProfile {
        let available = try await recordingProfiles().filter(\.usable)
        if let id {
            guard let profile = available.first(where: { $0.uuid == id }) else { throw AppError.message("ruleProfileUnavailable") }
            return profile
        }
        guard let profile = recordingDefaults.preferred(available) else { throw AppError.message("recordingNotConfigured") }
        return profile
    }
}

@MainActor
final class RecordingManagementModel: ObservableObject {
    struct Group: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        var recordings: [SavedRecording]
        let rules: [AutoRecordingRule]
        var channelOptions: AutoTimerChannelOptions?
        var error: AppError?
        var plannedError: AppError?

        func recordings(for rule: AutoRecordingRule) -> [SavedRecording] {
            recordings.filter { $0.autorec == rule.id }
        }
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
        let offline = AppError.message("managementDisconnected")
        let results = await withTaskGroup(of: Group.self, returning: [Group].self) { tasks in
            for source in sources {
                tasks.addTask {
                    guard let api = source.api else {
                        return Group(id: source.id, name: source.name, recordings: [], rules: [], error: offline)
                    }
                    do {
                        switch section {
                        case .planned:
                            return Group(id: source.id, name: source.name, recordings: try await api.plannedRecordings(), rules: [], error: nil)
                        case .failed:
                            return Group(id: source.id, name: source.name, recordings: try await api.failedRecordings(), rules: [], error: nil)
                        case .rules:
                            let rules = try await api.autoRecordingRules()
                            var group = Group(id: source.id, name: source.name, recordings: [], rules: rules, error: nil)
                            async let options = AutoTimerChannelOptions.load(from: api)
                            async let planned = rules.isEmpty ? [] : api.plannedRecordings()
                            do { group.channelOptions = try await options }
                            catch { group.error = AppError.wrapping(error) }
                            do { group.recordings = try await planned }
                            catch { group.plannedError = AppError.wrapping(error) }
                            return group
                        }
                    } catch {
                        return Group(id: source.id, name: source.name, recordings: [], rules: [], error: AppError.wrapping(error))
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
