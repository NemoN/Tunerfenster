import SwiftUI

struct RecordingOptionsButton<Label: View>: View {
    let request: RecordingOptionsView.Request?
    @ViewBuilder let label: () -> Label
    @State private var presented: RecordingOptionsView.Request?

    var body: some View {
        Button { presented = request } label: { label() }
            .disabled(request == nil)
            .sheet(item: $presented) { RecordingOptionsView(request: $0) }
    }
}

struct ManualRecordingButton: View {
    @ObservedObject var monitor: Monitor
    var iconOnly = false
    var didCreate: () -> Void = {}

    private var request: RecordingOptionsView.Request? {
        guard monitor.connected, let api = monitor.programmeAPI, !api.connection.isRemote else { return nil }
        let channels = monitor.channels.filter { $0.enabled != false }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard let first = channels.first else { return nil }
        let preferredID = channels.first { $0.uuid == monitor.programmeChannel?.uuid }?.uuid ?? first.uuid
        return .init(api: api, target: .manual(channels, preferredID: preferredID)) { options, manual in
            guard monitor.connected, monitor.programmeAPI === api, let manual,
                  monitor.channels.contains(where: { $0.uuid == manual.channel.uuid && $0.enabled != false }) else {
                throw AppError.message("recordingChanged")
            }
            _ = try await api.recordManually(manual, options: options, language: L10n.language)
            monitor.guideRefreshID = UUID()
            didCreate()
            Task {
                await monitor.recordings.refresh(background: true)
                await monitor.refresh()
            }
        }
    }

    var body: some View {
        RecordingOptionsButton(request: request) {
            RecordingStartLabel(title: L10n.text("manualRecordingAction"))
                .modifier(ManualRecordingLabel(iconOnly: iconOnly))
        }
        .help(L10n.text("manualRecordingAction"))
        .accessibilityIdentifier("manualRecording")
    }

    private struct ManualRecordingLabel: ViewModifier {
        let iconOnly: Bool

        @ViewBuilder func body(content: Content) -> some View {
            if iconOnly { content.labelStyle(.iconOnly) } else { content }
        }
    }
}

struct RecordingOptionsView: View {
    enum Target {
        case programme(title: String, channel: String?, startsNow: Bool = false)
        case manual([Channel], preferredID: String)

        var isManual: Bool {
            if case .manual = self { return true }
            return false
        }
    }

    struct Request: Identifiable {
        let id = UUID()
        let api: API
        let target: Target
        let submit: (RecordingOptions, ManualRecording?) async throws -> Void
    }

    let request: Request
    @Environment(\.dismiss) private var dismiss
    @State private var profiles = [RecordingProfile]()
    @State private var profileID = ""
    @State private var channelID = ""
    @State private var choosingChannel = false
    @State private var duration = "30"
    @State private var startLater = false
    @State private var start = Date().addingTimeInterval(3_600)
    @State private var preRoll = ""
    @State private var postRoll = ""
    @State private var loading = true
    @State private var submitting = false
    @State private var loadError: AppError?
    @State private var actionError: AppError?
    @State private var reload = UUID()

    private var options: RecordingOptions? {
        let before = preRoll.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = postRoll.trimmingCharacters(in: .whitespacesAndNewlines)
        guard startsNow || before.isEmpty || Int(before) != nil, after.isEmpty || Int(after) != nil else { return nil }
        return RecordingOptions(profileID: profileID, preRoll: startsNow ? nil : Int(before), postRoll: Int(after))
    }

    private var manualRecording: ManualRecording? {
        guard case .manual(let channels, _) = request.target, let channel = channels.first(where: { $0.uuid == channelID }),
              let minutes = Int(duration.trimmingCharacters(in: .whitespacesAndNewlines)), minutes > 0 else { return nil }
        return ManualRecording(channel: channel, start: startLater ? start : nil, duration: minutes)
    }

    private var startsNow: Bool {
        switch request.target {
        case .manual: return !startLater
        case .programme(_, _, let startsNow): return startsNow
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(request.target.isManual ? "manualRecordingTitle" : "recordingOptionsTitle")).font(.headline)
                if case .programme(let title, let channel, _) = request.target {
                    Text([title, channel].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            RecordingDiskSpaceView(api: request.api)
            if let loadError {
                Text(loadError.localizedDescription).foregroundStyle(ThemeColors.warning)
                Button(L10n.text("retryRecordings")) { reload = UUID() }
            } else if loading {
                ProgressView(L10n.text("recordingChecking")).controlSize(.small)
            } else {
                fields.disabled(submitting)
                if options?.isValid != true {
                    Text(L10n.text("recordingInvalidOptions")).font(.caption).foregroundStyle(ThemeColors.warning)
                } else if request.target.isManual, manualRecording == nil {
                    Text(L10n.text("recordingInvalidTime")).font(.caption).foregroundStyle(ThemeColors.warning)
                }
            }
            if let actionError {
                Text(actionError.localizedDescription).foregroundStyle(ThemeColors.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if submitting { ProgressView().controlSize(.small).accessibilityLabel(L10n.text("recordingRequesting")) }
                Spacer()
                Button(L10n.text("cancel")) { dismiss() }.buttonStyle(WorkspaceButtonStyle(compact: true))
                    .keyboardShortcut(.cancelAction).disabled(submitting)
                submitButton
                    .keyboardShortcut(.defaultAction)
                    .disabled(loading || loadError != nil || submitting || choosingChannel || options?.isValid != true
                              || (request.target.isManual && manualRecording == nil))
            }
        }
        .padding(22).frame(width: 430)
        .background(Color(nsColor: WorkspacePalette.panel))
        .interactiveDismissDisabled(submitting)
        .task(id: reload) { await loadProfiles() }
    }

    @ViewBuilder private var submitButton: some View {
        let title = L10n.text(startsNow ? "manualRecordingStart" : "globalSearchSchedule")
        let action: () -> Void = { Task { await submit() } }
        if request.target.isManual && startsNow {
            Button(action: action) { RecordingStartLabel(title: title) }
                .buttonStyle(WorkspaceButtonStyle(compact: true))
        } else {
            Button(title, action: action).buttonStyle(WorkspaceButtonStyle(prominent: true, compact: true))
        }
    }

    private var fields: some View {
        Form {
            if case .manual(let channels, _) = request.target {
                RecordingChannelPicker(channels: channels, selection: $channelID, showingChannels: $choosingChannel)
                minuteField("recordingDurationMinutes", text: $duration, placeholder: "30")
                Toggle(L10n.text("manualRecordingStartLater"), isOn: $startLater)
                if startLater {
                    DatePicker(L10n.text("plannedStart"), selection: $start, in: Date()...)
                }
            }
            Picker(L10n.text("recordingDVRProfile"), selection: $profileID) {
                ForEach(profiles) { profile in
                    Text(profile.name.isEmpty ? L10n.text("recordingDefaultProfile") : profile.name).tag(profile.uuid)
                }
            }
            minuteField("recordingPreRoll", text: $preRoll, placeholder: L10n.text("recordingServerDefault"))
                .disabled(startsNow)
            minuteField("recordingPostRoll", text: $postRoll, placeholder: L10n.text("recordingServerDefault"))
            Text(L10n.text(startsNow ? "recordingImmediatePaddingHint" : "recordingPaddingHint"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.columns)
    }

    private func minuteField(_ key: String, text: Binding<String>, placeholder: String) -> some View {
        TextField(L10n.text(key), text: text, prompt: Text(placeholder))
            .textFieldStyle(.roundedBorder)
    }

    private func loadProfiles() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let loaded = try await request.api.recordingProfiles().filter(\.usable)
            try Task.checkCancellation()
            guard let preferred = request.api.recordingDefaults.preferred(loaded) else { throw AppError.message("recordingNotConfigured") }
            profiles = loaded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            profileID = preferred.uuid
            preRoll = request.api.recordingDefaults.before.map(String.init) ?? ""
            postRoll = request.api.recordingDefaults.after.map(String.init) ?? ""
            if case .manual(_, let preferredID) = request.target { channelID = preferredID }
        } catch { if !Task.isCancelled { loadError = .wrapping(error) } }
    }

    private func submit() async {
        guard !submitting, let options, options.isValid, !request.target.isManual || manualRecording != nil else { return }
        submitting = true
        actionError = nil
        defer { submitting = false }
        do {
            try await request.submit(options, manualRecording)
            dismiss()
        } catch { actionError = .wrapping(error) }
    }
}
