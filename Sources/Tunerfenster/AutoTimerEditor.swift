import SwiftUI

struct AutoTimerEditor: View {
    let rule: AutoRecordingRule?
    let options: AutoTimerChannelOptions?
    let api: API?
    let previewBesideFields: Bool
    let scrollsFields: Bool
    let serverID: String
    let timeZone: TimeZone
    let busy: Bool
    let serverName: String?
    let save: (AutoRecordingRuleEdits) async -> Void
    let cancel: () -> Void
    let delete: (() async -> Void)?
    @State private var edits = AutoRecordingRuleEdits()
    @State private var confirmingDelete = false
    @State private var submitting = false
    @State private var showingChannels = false

    init(rule: AutoRecordingRule? = nil, options: AutoTimerChannelOptions?, api: API?, previewBesideFields: Bool = false,
         scrollsFields: Bool = false, serverID: String, busy: Bool,
         serverName: String? = nil, timeZone: TimeZone, initialEdits: AutoRecordingRuleEdits = .init(),
         save: @escaping (AutoRecordingRuleEdits) async -> Void, cancel: @escaping () -> Void,
         delete: (() async -> Void)? = nil) {
        self.rule = rule
        self.options = options
        self.api = api
        self.previewBesideFields = previewBesideFields
        self.scrollsFields = scrollsFields
        self.serverID = serverID
        self.busy = busy
        self.serverName = serverName
        self.timeZone = timeZone
        self.save = save
        self.cancel = cancel
        self.delete = delete
        _edits = State(initialValue: initialEdits)
    }

    private var title: Binding<String> { field(\.title, saved: rule?.title ?? "") }
    private var channel: Binding<String> { field(\.channel, saved: rule?.channel ?? "") }
    private var tag: Binding<String> { field(\.tag, saved: rule?.tag ?? "") }

    private func field<Value: Equatable>(_ path: WritableKeyPath<AutoRecordingRuleEdits, Value?>,
                                         saved: Value) -> Binding<Value> {
        Binding(get: { edits[keyPath: path] ?? saved }, set: { edits[keyPath: path] = $0 == saved ? nil : $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if scrollsFields {
                ScrollView { fieldsAndPreview.padding(3) }
            } else {
                fieldsAndPreview
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
        }
        .controlSize(.large)
        .disabled(busy || submitting)
        .onChange(of: serverID) { _, _ in
            edits = .init(title: edits.title, enabled: edits.enabled, weekdays: edits.weekdays, timeWindow: edits.timeWindow)
            showingChannels = false
        }
        .onChange(of: rule) { _, rule in
            if let rule { edits = edits.pending(on: rule) }
        }
        .alert(L10n.text("ruleDeleteConfirm", rule?.displayTitle ?? ""),
               isPresented: $confirmingDelete) {
            if let delete { Button(L10n.text("ruleDelete"), role: .destructive) { submit(delete) } }
            Button(L10n.text("cancel"), role: .cancel) {}
        } message: {
            Text([serverName, L10n.text("ruleDeleteNote")].compactMap { $0 }.joined(separator: "\n"))
        }
    }

    private var fieldsAndPreview: some View {
        let layout = previewBesideFields ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return layout {
            fields.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .contain)
            Divider()
            preview.frame(width: previewBesideFields ? 242 : nil, alignment: .leading)
        }
    }

    private var preview: some View {
        AutoTimerPreviewView(rule: edits.previewRule(basedOn: rule), requiresTitle: rule == nil || edits.title != nil, api: api,
                             channels: options?.channels ?? [], timeZone: timeZone)
            .id(api.map(ObjectIdentifier.init))
    }

    private var fields: some View {
        let channels = options?.channels ?? []
        let tags = options?.tags ?? []
        let visibleChannels = channels.filter { tag.wrappedValue.isEmpty || $0.tags?.contains(tag.wrappedValue) == true }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                let fullText = edits.fullText ?? rule?.fulltext ?? false
                let titleLabel = L10n.text(fullText ? "ruleSearchTerm" : "ruleTitle")
                Text(titleLabel).font(.callout.weight(.semibold))
                TextField(titleLabel, text: title).textFieldStyle(.roundedBorder)
                if rule != nil || !fullText {
                    Text(L10n.text(rule == nil ? "ruleSearchHelp" : "rulePatternHelp")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker(L10n.text("ruleChannelGroup"), selection: Binding(get: { tag.wrappedValue }, set: { newTag in
                tag.wrappedValue = newTag
                showingChannels = false
                if !newTag.isEmpty && !channels.contains(where: { $0.uuid == channel.wrappedValue && $0.tags?.contains(newTag) == true }) {
                    channel.wrappedValue = ""
                }
            })) {
                Text(L10n.text("guideAllGroups")).tag("")
                ForEach(tags) { Text($0.displayName).tag($0.key) }
                if !tag.wrappedValue.isEmpty && !tags.contains(where: { $0.key == tag.wrappedValue }) {
                    Text(L10n.text("ruleUnknownGroup")).tag(tag.wrappedValue)
                }
            }.disabled(options == nil || options?.tagError != nil)
            if let error = options?.tagError {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(ThemeColors.warning)
            }
            RecordingChannelPicker(channels: visibleChannels, selection: channel, showingChannels: $showingChannels,
                                   unrestrictedTitle: L10n.text(tag.wrappedValue.isEmpty ? "guideAllChannels" : "ruleGroupChannels"),
                                   missingSelectionTitle: channels.first { $0.uuid == channel.wrappedValue }?.name ??
                                        L10n.text(rule == nil ? "savedChannelMissing" : "managementUnknownChannel"))
                .disabled(options == nil)
            AutoTimerScheduleFields(weekdays: field(\.weekdays, saved: rule?.selectedWeekdays ?? Set(1...7)),
                                    window: field(\.timeWindow, saved: rule?.timeWindow ?? .anyTime), timeZone: timeZone)
            if let rule { Toggle(L10n.text("ruleEnabled"), isOn: field(\.enabled, saved: rule.enabled != false)) }
            if let api {
                AutoTimerRecordingFields(api: api, rule: rule, edits: $edits)
                    .id(ObjectIdentifier(api))
                RecordingDiskSpaceView(api: api)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        let changes = rule.map { edits.pending(on: $0) } ?? edits
        let needsTitle = rule == nil || changes.title != nil
        let channelAvailable = channel.wrappedValue.isEmpty || options?.channels.contains { $0.uuid == channel.wrappedValue } == true
        Button(L10n.text("connect")) { submit { await save(changes) } }
            .buttonStyle(WorkspaceButtonStyle(prominent: true))
            .disabled(showingChannels || changes == AutoRecordingRuleEdits() || (needsTitle && title.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                      || changes.weekdays?.isEmpty == true || (rule == nil && (options == nil || !channelAvailable)))
        if rule != nil && delete != nil {
            Button(role: .destructive) { confirmingDelete = true } label: {
                Label(L10n.text("ruleDelete"), systemImage: "trash")
            }.buttonStyle(WorkspaceButtonStyle())
        } else {
            Button(L10n.text("cancel"), action: cancel).buttonStyle(WorkspaceButtonStyle())
        }
    }

    private func submit(_ action: @escaping () async -> Void) {
        guard !busy, !submitting else { return }
        submitting = true
        Task { await action(); submitting = false }
    }
}
