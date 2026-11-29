import SwiftUI

struct RecordingManagementView: View {
    @ObservedObject private var language = LanguageStore.shared
    let sources: [RecordingServerSource]
    let preferredServerID: String
    let showServerNames: Bool
    let section: RecordingManagementSection
    let refreshID: UUID
    @StateObject private var model = RecordingManagementModel()
    @State private var selection: RecordingServerItemID?
    @State private var search = ""
    @State private var editing = false
    @State private var cancelling = false
    @State private var cancellation: Cancellation?
    @State private var creating = false
    @State private var start = Date()
    @State private var stop = Date()
    @State private var ruleTitle = ""
    @State private var ruleChannel = ""
    @State private var ruleEnabled = true
    @State private var ruleServerID = ""
    @State private var localRefreshID = UUID()
    @State private var formToken = UUID()

    private struct Row: Identifiable {
        let serverID: String
        let serverName: String
        let recording: SavedRecording?
        let rule: AutoRecordingRule?
        let channelName: String?
        var id: RecordingServerItemID { .init(serverID: serverID, itemID: recording?.id ?? rule?.id ?? "") }
        var name: String { recording?.name ?? (rule?.title?.isEmpty == false ? rule!.title! : L10n.text("ruleUntitled")) }
    }
    private struct Cancellation {
        let id: RecordingServerItemID
        let name: String
    }
    private var sourceIdentity: String {
        sources.map { "\($0.id)|\($0.name)|\($0.api?.connection.address ?? "")|\($0.api?.connection.username ?? "")|\($0.api?.connection.auth ?? "")" }.joined(separator: ";")
    }
    private var visibleGroups: [RecordingManagementModel.Group] {
        guard model.loadedSection == section else { return [] }
        let allowed = Set(sources.map(\.id))
        return model.groups.filter { allowed.contains($0.id) }
    }
    private var rows: [Row] {
        let items = visibleGroups.flatMap { group -> [Row] in
            if section == .rules {
                return group.rules.map { rule in
                    let channelName = (rule.channel ?? "").isEmpty ? L10n.text("guideAllChannels") :
                        group.channels.first { $0.uuid == rule.channel }?.name ?? L10n.text("managementUnknownChannel")
                    return Row(serverID: group.id, serverName: group.name, recording: nil, rule: rule,
                        channelName: channelName)
                }
            }
            return group.recordings.map { Row(serverID: group.id, serverName: group.name, recording: $0, rule: nil, channelName: $0.channelname) }
        }
        return items.sorted { a, b in
            if section == .rules {
                let order = a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.id.serverID < b.id.serverID : order == .orderedAscending
            }
            let aDate = a.recording?.start.flatMap { $0.isFinite ? $0 : nil } ?? (section == .planned ? .greatestFiniteMagnitude : 0)
            let bDate = b.recording?.start.flatMap { $0.isFinite ? $0 : nil } ?? (section == .planned ? .greatestFiniteMagnitude : 0)
            if aDate != bDate { return section == .planned ? aDate < bDate : aDate > bDate }
            return a.id.serverID == b.id.serverID ? a.id.itemID < b.id.itemID : a.id.serverID < b.id.serverID
        }
    }
    private var filteredRows: [Row] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return rows }
        return rows.filter { row in
            row.recording?.matches(term) == true || [row.name, row.channelName, row.serverName, row.rule?.comment]
                .compactMap { $0 }.contains { $0.localizedStandardContains(term) }
        }
    }
    private var selectedRow: Row? { rows.first { $0.id == selection } }
    private var recording: SavedRecording? { selectedRow?.recording }
    private var rule: AutoRecordingRule? { selectedRow?.rule }
    private var targetServerID: String { creating ? ruleServerID : selectedRow?.serverID ?? "" }
    private var targetAPI: API? { sources.first { $0.id == targetServerID }?.api }
    private var targetChannels: [Channel] { model.groups.first { $0.id == targetServerID }?.channels ?? [] }
    private var targetChannelsAvailable: Bool {
        guard let group = visibleGroups.first(where: { $0.id == targetServerID }) else { return false }
        return group.error == nil
    }
    private var activeSources: [RecordingServerSource] { sources.filter { $0.api != nil } }

    var body: some View {
        RecordingSplitView(name: "TunerfensterRecordingsV1", isVertical: true, minimumFirst: 280, minimumSecond: 320) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(section == .rules ? L10n.text("management_autoTimers") : section.title).font(.headline)
                    Spacer(minLength: 0)
                    if model.loading { ProgressView().controlSize(.small) }
                    if section == .rules {
                        Button { beginNewRule() } label: { Image(systemName: "plus") }
                            .help(L10n.text("ruleCreate")).accessibilityLabel(L10n.text("ruleCreate"))
                            .disabled(activeSources.isEmpty || model.loading)
                    }
                    Button { localRefreshID = UUID() } label: { Image(systemName: "arrow.clockwise") }
                        .help(L10n.text("refresh")).accessibilityLabel(L10n.text("refresh"))
                        .disabled(activeSources.isEmpty || model.loading)
                    Text(String(rows.count)).foregroundStyle(.secondary).monospacedDigit()
                }.padding(.horizontal, 12).padding(.top, 12)
                TextField(L10n.text("managementSearch"), text: $search)
                    .textFieldStyle(.roundedBorder).padding(.horizontal, 12)
                if let error = model.error {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(ThemeColors.warning).font(.callout).padding(.horizontal, 12)
                }
                ForEach(visibleGroups.filter { $0.error != nil }) { group in
                    Label(showServerNames ? "\(group.name): \(group.error ?? "")" : group.error ?? "", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(ThemeColors.warning).font(.caption).padding(.horizontal, 12)
                }
                if activeSources.isEmpty {
                    empty("managementDisconnected", symbol: "wifi.slash")
                } else if (model.loading && visibleGroups.isEmpty) || model.loadedSection != section {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !visibleGroups.isEmpty && visibleGroups.allSatisfy({ $0.error != nil && $0.recordings.isEmpty && $0.rules.isEmpty }) {
                    empty("managementAllUnavailable", symbol: "exclamationmark.triangle")
                } else if filteredRows.isEmpty {
                    empty(search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "managementEmpty_" + section.rawValue : "managementNoResults",
                          symbol: section == .rules ? "repeat" : "calendar")
                } else {
                    List(selection: $selection) {
                        ForEach(filteredRows) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(row.name).lineLimit(1)
                                    Spacer(minLength: 4)
                                    if row.recording?.isRunning == true {
                                        Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(ThemeColors.recording)
                                            .help(L10n.text("recordingInProgress"))
                                    } else if row.recording != nil {
                                        Image(systemName: section == .planned ? "clock" : "exclamationmark.triangle")
                                            .foregroundStyle(section == .failed ? ThemeColors.warning : .secondary)
                                            .help(L10n.text(section == .planned ? "guideScheduled" : "management_failed"))
                                    }
                                    if row.rule?.enabled == false { Text(L10n.text("ruleDisabled")).foregroundStyle(.secondary) }
                                }
                                Text([row.channelName, row.recording?.dateLabel, showServerNames ? row.serverName : nil]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }.tag(row.id)
                        }
                    }.listStyle(.inset).scrollContentBackground(.hidden)
                }
            }
            .frame(minWidth: 280, idealWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
            .recordingPanel()
        } second: {
            ScrollView { details.frame(maxWidth: .infinity, alignment: .leading).padding(18) }
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .recordingPanel()
        }
        .onChange(of: section) { _, _ in resetSelection(); search = "" }
        .onChange(of: sourceIdentity) { _, _ in resetSelection() }
        .onChange(of: selection) { _, _ in editing = false; creating = false; formToken = UUID() }
        .onChange(of: model.groups) { _, _ in
            if selection != nil && selectedRow == nil { resetSelection() }
        }
        .task(id: "\(section.rawValue)|\(refreshID)|\(localRefreshID)|\(sourceIdentity)|\(language.language.rawValue)") {
            await model.refresh(sources: sources, section: section)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await model.refresh(sources: sources, section: section, background: true)
            }
        }
        .confirmationDialog(L10n.text("cancelPlannedConfirm"), isPresented: $cancelling) {
            Button(L10n.text("cancelPlannedAction"), role: .destructive) {
                guard let cancellation,
                      let api = sources.first(where: { $0.id == cancellation.id.serverID })?.api else { return }
                Task {
                    if await model.perform(sources: sources, section: section, action: { try await api.cancelPlannedRecording(id: cancellation.id.itemID) }) {
                        if selection == cancellation.id { selection = nil }
                    }
                }
            }
            Button(L10n.text("cancel"), role: .cancel) { }
        } message: { Text(cancellation?.name ?? "") }
    }

    private func resetSelection() { selection = nil; editing = false; creating = false; cancelling = false; cancellation = nil; formToken = UUID() }
    private func empty(_ key: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2)
            Text(L10n.text(key)).multilineTextAlignment(.center).font(.callout)
        }.foregroundStyle(.secondary).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var details: some View {
        if creating || editing && section == .rules {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text(creating ? "ruleCreate" : "ruleEdit")).font(.headline)
                if creating && sources.count > 1 {
                    Picker(L10n.text("serverList"), selection: $ruleServerID) {
                        ForEach(sources, id: \.id) { source in Text(source.name).tag(source.id).disabled(source.api == nil) }
                    }.onChange(of: ruleServerID) { _, _ in ruleChannel = "" }
                }
                TextField(L10n.text("ruleTitle"), text: $ruleTitle)
                Picker(L10n.text("guideChannel"), selection: $ruleChannel) {
                    Text(L10n.text("guideAllChannels")).tag("")
                    ForEach(targetChannels, id: \.uuid) { Text($0.name).tag($0.uuid) }
                }
                if !creating { Toggle(L10n.text("ruleEnabled"), isOn: $ruleEnabled) }
                HStack {
                    Button(L10n.text("cancel")) { creating = false; editing = false }
                    Button(L10n.text("connect")) { saveRule() }.disabled(targetAPI == nil || !targetChannelsAvailable || ruleTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.loading)
                }
                Text(L10n.text(creating ? "ruleSearchHelp" : "rulePatternHelp")).font(.caption).foregroundStyle(.secondary)
            }
        } else if editing, let item = recording, section == .planned {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.name).font(.headline)
                DatePicker(L10n.text("plannedStart"), selection: $start)
                DatePicker(L10n.text("plannedEnd"), selection: $stop)
                HStack {
                    Button(L10n.text("cancel")) { editing = false }
                    Button(L10n.text("connect")) {
                        guard let api = targetAPI else { return }
                        let begin = start, end = stop, token = formToken
                        Task {
                            let saved = await model.perform(sources: sources, section: section) {
                                try await api.savePlannedRecording(id: item.id, start: begin, stop: end)
                            }
                            if saved && formToken == token { editing = false }
                        }
                    }.disabled(stop <= start || start <= Date() || model.loading || targetAPI == nil)
                }
            }
        } else if let item = recording, let row = selectedRow, section != .rules {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.name).font(.headline)
                if showServerNames { Text(row.serverName).foregroundStyle(.secondary) }
                if let date = item.dateLabel { Text(date).foregroundStyle(.secondary) }
                if let channel = item.channelname { Text(channel).foregroundStyle(.secondary) }
                if section == .planned { Text(L10n.text(item.isRunning ? "recordingInProgress" : "guideScheduled")) }
                else { Text(item.status?.isEmpty == false ? item.status! : L10n.text("management_failed")) }
                if let detail = item.detail { Text(detail).textSelection(.enabled) }
                if section == .planned && item.sched_status == "scheduled", let begin = item.start, let end = item.stop, begin > Date().timeIntervalSince1970 {
                    HStack {
                        Button(L10n.text("plannedEdit")) { start = Date(timeIntervalSince1970: begin); stop = Date(timeIntervalSince1970: end); formToken = UUID(); editing = true }
                        Button(L10n.text("cancelPlannedAction")) {
                            cancellation = Cancellation(id: row.id, name: row.name)
                            cancelling = true
                        }
                    }.disabled(targetAPI == nil || model.loading)
                }
            }
        } else if let item = rule, let row = selectedRow, section == .rules {
            VStack(alignment: .leading, spacing: 12) {
                Text(row.name).font(.headline)
                if showServerNames { Text(row.serverName).foregroundStyle(.secondary) }
                Text(row.channelName ?? L10n.text("guideAllChannels"))
                Text(L10n.text(item.enabled == false ? "ruleDisabled" : "ruleEnabled"))
                if let comment = item.comment, !comment.isEmpty { Text(comment).foregroundStyle(.secondary) }
                Button(L10n.text("ruleEdit")) { ruleTitle = item.title ?? ""; ruleChannel = item.channel ?? ""; ruleEnabled = item.enabled != false; formToken = UUID(); editing = true }
                    .disabled(targetAPI == nil || !targetChannelsAvailable || model.loading)
            }
        } else { Text(L10n.text("managementSelect")).foregroundStyle(.secondary) }
    }

    private func beginNewRule() {
        ruleTitle = ""; ruleChannel = ""; ruleEnabled = true; formToken = UUID()
        ruleServerID = activeSources.first { $0.id == preferredServerID }?.id ?? activeSources.first?.id ?? ""
        creating = true; editing = false
    }
    private func saveRule() {
        guard let api = targetAPI else { return }
        let title = ruleTitle, channel = ruleChannel, enabled = ruleEnabled, id = rule?.id, newRule = creating, token = formToken
        Task {
            let ok = await model.perform(sources: sources, section: section) {
                if let id, !newRule { try await api.saveAutoRecordingRule(id: id, title: title, channel: channel, enabled: enabled) }
                else { try await api.createAutoRecordingRule(title: title, channel: channel) }
            }
            if ok && formToken == token { creating = false; editing = false }
        }
    }
}
