import SwiftUI

/// One inspector per source connection. Event selection can change without
/// fetching the entire rule catalogue again or retargeting an open editor.
struct GuideAutoTimerControls<ProgrammeActions: View>: View {
    let selection: GuideSelectedProgramme
    let api: API
    let channel: Channel?
    let cachedOptions: AutoTimerChannelOptions?
    let timeZone: TimeZone
    let guideIndex: GuideRecordingIndex?
    let usesGuideIndex: Bool
    let refreshID: UUID
    let didChange: () -> Void
    @ViewBuilder let programmeActions: () -> ProgrammeActions

    @State private var rules: [AutoRecordingRule]?
    @State private var otherServerIndex: GuideRecordingIndex?
    @State private var recording: RecordingEntry?
    @State private var checkedRecordingID: String?
    @State private var recordingLookupError: AppError?
    @State private var loadError: AppError?
    @State private var actionError: AppError?
    @State private var editing: GuideAutoTimerRequest?
    @State private var deleting: AutoRecordingRule?
    @State private var busy = false
    @State private var revision = UUID()

    private var index: GuideRecordingIndex? { usesGuideIndex ? guideIndex : otherServerIndex }

    // The upcoming index excludes completed recordings. Resolve their exact
    // DVR link separately when the EPG still supplies a recording UUID.
    private var recordingLookupID: String? {
        guard index?.status(for: selection.event) == nil, let id = selection.event.dvrUuid,
              RecordingProgressOutbox.validUUID(id) else { return nil }
        return id
    }

    private var matches: [AutoRecordingRule] {
        let event = selection.event
        var linked = index?.autoTimerIDs(for: event) ?? []
        if recordingLookupID != nil, let recording, recording.matches(event), let id = recording.autorec { linked.insert(id) }
        return rules?.filter { $0.covers(event, channelTags: channel?.tags ?? [], linkedIDs: linked, timeZone: timeZone) } ?? []
    }

    var body: some View {
        let matches = matches
        VStack(alignment: .leading, spacing: 8) {
            let waitingForRecording = recordingLookupID != nil && checkedRecordingID != recordingLookupID
            GuideFilterLayout {
                programmeActions()
                if rules != nil && loadError == nil && matches.isEmpty && !waitingForRecording {
                    Button { open(nil) } label: { Label(L10n.text("guideCreateAutoTimer"), systemImage: "plus") }
                        .disabled(busy || selection.event.channelUuid.isEmpty)
                }
            }
            if matches.isEmpty && loadError == nil && (rules == nil || (waitingForRecording && recordingLookupError == nil)) {
                ProgressView().controlSize(.small).accessibilityLabel(L10n.text("management_autoTimers"))
            } else if !matches.isEmpty {
                Label(L10n.text(matches.count == 1 ? "guideMatchingAutoTimer" : "guideMatchingAutoTimers"), systemImage: "repeat")
                    .font(.callout.weight(.semibold))
                ForEach(matches) { rule in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.displayTitle).font(.callout).textSelection(.enabled)
                        Text(scope(of: rule)).font(.caption).foregroundStyle(.secondary)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { actions(for: rule) }
                            VStack(alignment: .leading, spacing: 5) { actions(for: rule) }
                        }.disabled(busy)
                    }
                    if rule.id != matches.last?.id { Divider() }
                }
            }
            if let error = actionError ?? loadError ?? (matches.isEmpty && waitingForRecording ? recordingLookupError : nil) {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(ThemeColors.warning)
            }
        }
        .buttonStyle(WorkspaceButtonStyle())
        .sheet(item: $editing) { request in
            GuideAutoTimerSheet(request: request) {
                editing = nil
                refreshAfterChange()
            }
        }
        .alert(L10n.text("ruleDeleteConfirm", deleting?.displayTitle ?? ""),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { rule in
            Button(L10n.text("ruleDelete"), role: .destructive) {
                busy = true
                Task { await delete(rule) }
            }
            Button(L10n.text("cancel"), role: .cancel) {}
        } message: { rule in Text(scope(of: rule) + "\n" + L10n.text("ruleDeleteNote")) }
        .task(id: [refreshID, revision]) {
            while !Task.isCancelled {
                do {
                    let updated = try await api.autoRecordingRules()
                    if !usesGuideIndex, let entries: [RecordingEntry] = try? await api.all("dvr/entry/grid_upcoming") {
                        try Task.checkCancellation()
                        otherServerIndex = GuideRecordingIndex(entries: entries)
                    }
                    try Task.checkCancellation()
                    if rules != updated { rules = updated }
                    loadError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    loadError = .context("guideAutoTimerLoadFailed", .wrapping(error))
                }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
        .task(id: [recordingLookupID ?? "", revision.uuidString, refreshID.uuidString]) {
            recording = nil
            checkedRecordingID = nil
            recordingLookupError = nil
            guard let id = recordingLookupID else { return }
            while !Task.isCancelled {
                do {
                    let entry = try await api.recordingStatus(uuid: id)
                    try Task.checkCancellation()
                    recording = entry
                    checkedRecordingID = id
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    recordingLookupError = .context("guideAutoTimerLoadFailed", .wrapping(error))
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                }
            }
        }
    }

    @ViewBuilder private func actions(for rule: AutoRecordingRule) -> some View {
        Button(L10n.text("plannedEdit")) { open(rule) }
            .accessibilityLabel(L10n.text("guideEditNamedRule", rule.displayTitle))
            .accessibilityIdentifier("edit-auto-timer-" + rule.id)
        Button(role: .destructive) { deleting = rule } label: {
            Label(L10n.text("ruleDelete"), systemImage: "trash")
        }
        .accessibilityLabel(L10n.text("guideDeleteNamedRule", rule.displayTitle))
        .accessibilityIdentifier("delete-auto-timer-" + rule.id)
    }

    private func scope(of rule: AutoRecordingRule) -> String {
        var parts = [String]()
        if rule.channel?.isEmpty == false {
            let name = cachedOptions?.channels.first { $0.uuid == rule.channel }?.name
            parts.append(name ?? (selection.event.channelUuid == rule.channel ? selection.channelName : L10n.text("managementUnknownChannel")))
        }
        if let tag = rule.tag, !tag.isEmpty {
            parts.append(cachedOptions?.tags.first { $0.key == tag }?.displayName ?? L10n.text("ruleChannelGroup"))
        }
        if parts.isEmpty { parts.append(L10n.text("guideAllChannels")) }
        if let schedule = rule.scheduleLabel {
            let date = selection.event.startDate
            let sameOffset = timeZone.secondsFromGMT(for: date) == TimeZone.autoupdatingCurrent.secondsFromGMT(for: date)
            parts.append(sameOffset ? schedule : schedule + " (" + timeZone.identifier + ")")
        }
        if rule.enabled == false { parts.append(L10n.text("ruleDisabled")) }
        return parts.joined(separator: " · ")
    }

    private func open(_ rule: AutoRecordingRule?) {
        editing = GuideAutoTimerRequest(serverID: selection.serverID, title: selection.event.title, channel: selection.event.channelUuid, api: api, timeZone: timeZone, cachedOptions: cachedOptions, rule: rule)
    }

    private func delete(_ rule: AutoRecordingRule) async {
        defer { busy = false }
        actionError = nil
        do {
            try await api.deleteAutoRecordingRule(id: rule.id)
            rules?.removeAll { $0.id == rule.id }
            refreshAfterChange()
        } catch { actionError = .wrapping(error) }
    }

    private func refreshAfterChange() {
        actionError = nil
        rules = nil
        revision = UUID()
        didChange()
    }
}
