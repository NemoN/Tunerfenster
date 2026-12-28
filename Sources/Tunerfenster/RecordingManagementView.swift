import SwiftUI

struct RecordingManagementView<Sections: View>: View {
    @Environment(\.workspaceAccent) private var accent
    @ObservedObject private var notifications = RecordingNotifications.shared
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var fleet: ServerFleet
    @State private var seriesTarget: Row?
    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @State private var listSize = CGSize.zero
    let sources: [RecordingServerSource]
    let preferredServerID: String
    let showServerNames: Bool
    let section: RecordingManagementSection
    let refreshID: UUID
    let openSection: (RecordingWorkspaceSection) -> Void
    let sections: Sections
    @StateObject private var model = RecordingManagementModel()
    @State private var selection: RecordingServerItemID?
    private struct LinkedItem {
        let id: RecordingServerItemID
        let section: RecordingWorkspaceSection
    }
    @State private var linkedItem: LinkedItem?
    @State private var search = ""
    @State private var cancelling = false
    @State private var cancellation: Cancellation?
    @State private var creationID: UUID?
    @State private var ruleServerID = ""
    @State private var localRefreshID = UUID()

    private struct Row: Identifiable {
        let serverID: String
        let serverName: String
        let recording: SavedRecording?
        let rule: AutoRecordingRule?
        let channelName: String?
        var id: RecordingServerItemID { .init(serverID: serverID, itemID: recording?.id ?? rule?.id ?? "") }
        var name: String { recording?.name ?? rule?.displayTitle ?? L10n.text("ruleUntitled") }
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
                    let channel = rule.channel.flatMap { id in id.isEmpty ? nil :
                        group.channelOptions?.channels.first { $0.uuid == id }?.name ?? L10n.text("managementUnknownChannel") }
                    let tag = rule.tag.flatMap { id in id.isEmpty ? nil :
                        group.channelOptions?.tags.first { $0.key == id }?.displayName ?? L10n.text("ruleUnknownGroup") }
                    let channelName = [tag, channel].compactMap { $0 }.joined(separator: " · ")
                    return Row(serverID: group.id, serverName: group.name, recording: nil, rule: rule,
                        channelName: channelName.isEmpty ? L10n.text("guideAllChannels") : channelName)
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
    private var targetAPI: API? { sources.first { $0.id == selectedRow?.serverID }?.api }
    private var activeSources: [RecordingServerSource] { sources.filter { $0.api != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceHeaderRow {
                WorkspaceSearch(title: L10n.text("managementSearch"), text: $search)
                Spacer(minLength: 4)
                if section == .rules {
                    Button { beginNewRule() } label: { Label(L10n.text("ruleCreate"), systemImage: "plus") }
                        .disabled(activeSources.isEmpty || model.loading)
                }
                let count = filteredRows.count
                WorkspaceCount(title: section == .rules
                               ? L10n.text(count == 1 ? "autoTimerCountOne" : "autoTimerCount", String(count))
                               : recordingCountLabel(count))
                WorkspaceRefreshButton { localRefreshID = UUID() }
                    .disabled(activeSources.isEmpty || model.loading)
            }
            sections
            managementSplit.recordingWorkspaceInsets()
        }
        .sheet(item: $seriesTarget) { row in
            if let source = sources.first(where: { $0.id == row.serverID }),
               let monitor = fleet.nodes.first(where: { $0.id == row.serverID })?.monitor,
               let title = row.recording?.seriesTitle {
                SeriesOverviewView(title: title, episodes: nil, source: source, monitor: monitor,
                    progress: { $0.progress }, play: { item in
                        guard monitor.programmeAPI === source.api else { return }
                        fleet.activate(row.serverID)
                        guard fleet.activeID == row.serverID else { return }
                        openSection(.recordings)
                        monitor.recordings.reveal(item, fromServer: true)
                        Task { await monitor.recordings.play(item) }
                    }, changed: { localRefreshID = UUID() })
            }
        }
        .onChange(of: section) { _, section in
            resetSelection()
            search = ""
            if section != linkedItem?.section.managementSection { linkedItem = nil }
        }
        .onChange(of: sourceIdentity) { _, _ in
            resetSelection()
            if let linkedItem, !sources.contains(where: { $0.id == linkedItem.id.serverID }) { self.linkedItem = nil }
        }
        .onChange(of: notifications.planningSelection, initial: true) { _, target in
            guard section == .planned, let target, sources.contains(where: { target.matches($0) }) else { return }
            notifications.planningSelection = nil
            search = ""
            let id = RecordingServerItemID(serverID: target.serverID, itemID: target.recordingID)
            if rows.contains(where: { $0.id == id }) {
                linkedItem = nil
                selection = id
            } else {
                linkedItem = LinkedItem(id: id, section: .planned)
                localRefreshID = UUID()
            }
        }
        .onChange(of: selection) { _, id in
            creationID = nil
            if section == linkedItem?.section.managementSection, id != nil, selectedRow != nil { linkedItem = nil }
        }
        .onChange(of: filteredRows.map(\.id), initial: true) { _, ids in
            if let linkedItem {
                if section == linkedItem.section.managementSection, ids.contains(linkedItem.id) { selection = linkedItem.id }
            } else if creationID == nil && !ids.contains(where: { $0 == selection }) {
                selection = ids.first
            }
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

    private var managementSplit: some View {
        RecordingSplitView(name: "TunerfensterRecordingWorkspaceList", isVertical: true, minimumFirst: 255,
                           minimumSecond: 330, initialFraction: 0.27, initialLength: 600) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(section == .planned ? L10n.text("plannedRecordings") : section == .rules ? L10n.text("management_autoTimers") : section.title)
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    if model.loading { ProgressView().controlSize(.small) }
                }.padding(.horizontal, RecordingWorkspaceLayout.panelInset).padding(.top, RecordingWorkspaceLayout.panelInset)
                if section == .planned {
                    ForEach(sources, id: \.id) { source in
                        HStack {
                            RecordingDiskSpaceView(api: source.api, serverName: showServerNames ? source.name : nil)
                            Spacer()
                            if let group = visibleGroups.first(where: { $0.id == source.id }), source.api != nil {
                                RecordingForecastButton(source: source, items: group.recordings, refresh: { localRefreshID = UUID() }) { id in
                                    search = ""
                                    selection = RecordingServerItemID(serverID: source.id, itemID: id)
                                }
                            }
                        }.padding(.horizontal, RecordingWorkspaceLayout.panelInset)
                    }
                }
                Divider().padding(.horizontal, RecordingWorkspaceLayout.panelInset)
                if let error = model.error {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(ThemeColors.warning).font(.callout).padding(.horizontal, 12)
                }
                ForEach(visibleGroups.filter { $0.error != nil }) { group in
                    Label(showServerNames ? "\(group.name): \(group.error?.localizedDescription ?? "")" : group.error?.localizedDescription ?? "", systemImage: "exclamationmark.triangle")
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
                    ScrollViewReader { proxy in
                        List(selection: $selection) {
                            ForEach(filteredRows) { row in
                                managementRow(row).tag(row.id).id(row.id)
                            }
                        }.listStyle(.inset)
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { listSize = $0 }
                            .padding(.horizontal, RecordingWorkspaceLayout.listInset)
                            .scrollContentBackground(.hidden)
                        .onChange(of: selection, initial: true) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                    }
                }
            }
            .frame(minWidth: 255, idealWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
            .recordingPanel()
        } second: {
            GeometryReader { geometry in
                ScrollView {
                    details(wide: geometry.size.width >= 680).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RecordingWorkspaceLayout.panelInset)
                }
            }
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .recordingPanel()
        }
    }

    private func managementRow(_ row: Row) -> some View {
        let selected = selection == row.id
        let compact = listStyle.compact(width: listSize.width, height: listSize.height, minimumWidth: 420)
        return HStack(spacing: 9) {
            if let item = row.recording {
                RecordingRowPicture(monitor: fleet.nodes.first { $0.id == row.serverID }?.monitor, item: item, compact: compact)
            } else {
            Image(systemName: row.rule != nil ? "repeat" : section == .failed ? "exclamationmark.triangle" : "calendar")
                .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            }
            VStack(alignment: .leading, spacing: compact ? 1 : 4) {
                Text(row.name).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color(nsColor: accent.workspace.text) : .primary)
                Text([row.channelName, row.recording?.compactDateLabel, row.rule?.enabled == false ? L10n.text("ruleDisabled") : nil,
                      row.recording?.isRunning == true ? L10n.text("recordingInProgress") : nil, showServerNames ? row.serverName : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            }.lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 34 : 50, alignment: .leading)
        .recordingSelection(selected)
        .help([row.name, row.channelName, row.recording?.dateLabel].compactMap { $0 }.joined(separator: " · "))
    }

    private func resetSelection() { selection = nil; creationID = nil; cancelling = false; cancellation = nil }
    private func empty(_ key: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2)
            Text(L10n.text(key)).multilineTextAlignment(.center).font(.callout)
        }.foregroundStyle(.secondary).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func details(wide: Bool) -> some View {
        if section == .rules, let creationID {
            VStack(alignment: .leading, spacing: 14) {
                detailHeader(L10n.text("ruleCreate"), metadata: [])
                Divider()
                if sources.count > 1 {
                    Picker(L10n.text("serverList"), selection: $ruleServerID) {
                        ForEach(sources, id: \.id) { source in Text(source.name).tag(source.id).disabled(source.api == nil) }
                    }.disabled(model.loading)
                }
                ruleEditor(rule: nil, serverID: ruleServerID, wide: wide)
            }.frame(maxWidth: wide ? 790 : 530, alignment: .leading).id(creationID)
        } else if let item = recording, let row = selectedRow {
            VStack(alignment: .leading, spacing: 14) {
                ProgrammeHeading(api: targetAPI, references: item.imageReferences) {
                    detailHeader(item.programmeTitle, metadata: [item.channelname, item.dateLabel, showServerNames ? row.serverName : nil])
                }
                Divider()
                Label(section == .planned ? L10n.text(item.isRunning ? "recordingInProgress" : "guideScheduled") :
                        item.failureReason, systemImage: section == .planned ? "record.circle" : "exclamationmark.triangle")
                    .font(.callout.weight(.medium))
                if section == .planned, item.isRunning, let api = targetAPI, !api.connection.isRemote {
                    RunningRecordingButton(api: api, target: .recording(item.id))
                    RecordingExtensionControl(api: api, uuid: item.id, stop: item.stop_real) { localRefreshID = UUID() }
                        .id(row.id).id(ObjectIdentifier(api))
                }
                if section == .planned, item.seriesTitle != nil {
                    Button { seriesTarget = row } label: {
                        Label(L10n.text("seriesOverview"), systemImage: "rectangle.stack")
                    }.buttonStyle(WorkspaceButtonStyle())
                }
                if section == .planned, let target = item.autoTimerID(on: row.serverID) {
                    Button {
                        open(target, in: .rules)
                    } label: {
                        Label(L10n.text("openSourceAutoTimer"), systemImage: "arrow.right.circle")
                    }
                    .buttonStyle(WorkspaceButtonStyle())
                    .help(item.autorec_caption.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.text("openSourceAutoTimer"))
                }
                if section == .planned, item.sched_status == "scheduled", let begin = item.start, let end = item.stop,
                   begin.isFinite, end.isFinite, begin > Date().timeIntervalSince1970 {
                    PlannedTimeEditor(savedStart: Date(timeIntervalSince1970: begin), savedEnd: Date(timeIntervalSince1970: end),
                                      busy: model.loading || targetAPI == nil, save: { start, stop in
                        guard let api = targetAPI else { return }
                        Task { _ = await model.perform(sources: sources, section: .planned) {
                            try await api.savePlannedRecording(id: item.id, start: start, stop: stop)
                        } }
                    }, cancelRecording: {
                        cancellation = Cancellation(id: row.id, name: row.name)
                        cancelling = true
                    }).id(row.id)
                }
                if item.detail != nil || item.subtitleText != nil || !item.imageReferences.isEmpty {
                    Divider()
                    if let subtitle = item.subtitleText { Text(subtitle).font(.headline).textSelection(.enabled) }
                    ProgrammeArtwork(api: targetAPI, references: item.imageReferences, detail: item.detail, hasHeading: true)
                }
            }
        } else if let row = selectedRow, let rule = row.rule {
            VStack(alignment: .leading, spacing: 14) {
                detailHeader(row.name, metadata: [row.channelName, showServerNames ? row.serverName : nil])
                Divider()
                ruleEditor(rule: rule, serverID: row.serverID, wide: wide)
                if let group = visibleGroups.first(where: { $0.id == row.serverID }) {
                    Divider()
                    plannedByRule(rule, group: group)
                }
                if let comment = rule.comment, !comment.isEmpty {
                    Text(comment).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }.frame(maxWidth: wide ? 790 : 530, alignment: .leading).id(row.id)
        } else if let linkedItem, section == linkedItem.section.managementSection {
            if model.loading || model.loadedSection != section {
                ProgressView().controlSize(.small)
            } else {
                empty(section == .rules ? "sourceAutoTimerUnavailable" : "linkedRecordingUnavailable", symbol: "link")
            }
        } else { empty("managementSelect", symbol: section == .rules ? "repeat" : "calendar") }
    }

    private func open(_ id: RecordingServerItemID, in section: RecordingWorkspaceSection) {
        linkedItem = LinkedItem(id: id, section: section)
        openSection(section)
    }

    @ViewBuilder private func plannedByRule(_ rule: AutoRecordingRule, group: RecordingManagementModel.Group) -> some View {
        let recordings = group.recordings(for: rule)
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("plannedRecordings")).font(.headline)
            if let error = group.plannedError {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(ThemeColors.warning)
            } else if recordings.isEmpty {
                Text(L10n.text("ruleNoPlannedRecordings")).font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(recordings) { item in
                        Button {
                            open(.init(serverID: group.id, itemID: item.id), in: .planned)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).font(.callout.weight(.medium))
                                    Text([item.channelname, item.dateLabel].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if item.id != recordings.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func detailHeader(_ title: String, metadata: [String?]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 18, weight: .bold)).textSelection(.enabled)
            let line = metadata.compactMap { $0 }.joined(separator: " · ")
            if !line.isEmpty { Text(line).font(.callout).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)) }
        }
    }

    private func ruleEditor(rule: AutoRecordingRule?, serverID: String, wide: Bool) -> some View {
        let group = visibleGroups.first { $0.id == serverID }
        let source = sources.first { $0.id == serverID }
        let api = source?.api
        let token = creationID
        return AutoTimerEditor(rule: rule, options: group?.channelOptions, api: api, previewBesideFields: wide,
                               serverID: serverID, busy: model.loading || api == nil,
                               serverName: showServerNames ? group?.name : nil, timeZone: source?.timeZone ?? .autoupdatingCurrent, save: { edits in
            guard let api else { return }
            let saved = await model.perform(sources: sources, section: .rules) {
                if let rule { try await api.saveAutoRecordingRule(id: rule.id, edits: edits) }
                else { try await api.createAutoRecordingRule(edits) }
            }
            if saved, let token, creationID == token { finishCreating() }
        }, cancel: finishCreating, delete: {
            guard let api, let rule else { return }
            _ = await model.perform(sources: sources, section: .rules) { try await api.deleteAutoRecordingRule(id: rule.id) }
        })
    }

    private func beginNewRule() {
        linkedItem = nil
        ruleServerID = activeSources.first { $0.id == preferredServerID }?.id ?? activeSources.first?.id ?? ""
        creationID = UUID()
    }

    private func finishCreating() {
        creationID = nil
        if selectedRow == nil { selection = filteredRows.first?.id }
    }
}
