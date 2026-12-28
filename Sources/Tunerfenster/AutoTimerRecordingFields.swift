import SwiftUI

struct AutoTimerRecordingFields: View {
    let api: API
    let rule: AutoRecordingRule?
    @Binding var edits: AutoRecordingRuleEdits
    @State private var schema: AutoTimerSchema?
    @State private var profiles = [RecordingProfile]()
    @State private var error: AppError?
    @State private var retry = 0
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                if let schema {
                    choicePicker("ruleDuplicateMode", property: schema["record"], saved: rule?.record,
                                 edit: $edits.duplicateMode, label: duplicateLabel)
                    if schema["config_name"] != nil, !profiles.isEmpty { profilePicker }
                    choicePicker("recordingPreRoll", property: schema["start_extra"], saved: rule?.start_extra,
                                 edit: $edits.preRoll, label: paddingLabel)
                    choicePicker("recordingPostRoll", property: schema["stop_extra"], saved: rule?.stop_extra,
                                 edit: $edits.postRoll, label: paddingLabel)
                    choicePicker("ruleBroadcastType", property: schema["btype"], saved: rule?.btype,
                                 edit: $edits.broadcastType) { choice in
                        (0...3).contains(choice.key) ? L10n.text("ruleBroadcast" + String(choice.key)) : choice.val
                    }
                    if schema["fulltext"] != nil, (rule?.serieslink ?? "").isEmpty {
                        Toggle(L10n.text("ruleFullText"), isOn: binding($edits.fullText, saved: rule?.fulltext ?? false))
                    }
                } else if error == nil {
                    ProgressView().controlSize(.small)
                }
                if let error {
                    Text(error.localizedDescription).font(.caption).foregroundStyle(ThemeColors.warning)
                    Button(L10n.text("retryRecordings")) { retry += 1 }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)
        } label: {
            Text(L10n.text("ruleRecordingOptions")).font(.callout.weight(.semibold))
        }
        .task(id: retry) {
            error = nil
            do {
                let schema: AutoTimerSchema = try await api.read("dvr/autorec/class")
                try Task.checkCancellation()
                self.schema = schema
                if schema["config_name"] != nil {
                    let available = try await api.recordingProfiles().filter(\.usable)
                    try Task.checkCancellation()
                    profiles = available
                    if available.isEmpty { error = .message("recordingNotConfigured") }
                }
            } catch {
                if !Task.isCancelled { self.error = .wrapping(error) }
            }
        }
    }

    private func binding<Value: Equatable>(_ edit: Binding<Value?>, saved: Value) -> Binding<Value> {
        Binding(get: { edit.wrappedValue ?? saved }, set: { edit.wrappedValue = $0 == saved ? nil : $0 })
    }

    @ViewBuilder private func choicePicker(_ title: String, property: AutoTimerSchema.Property?, saved: Int?,
                                           edit: Binding<Int?>, label: @escaping (AutoTimerSchema.Choice) -> String) -> some View {
        if let property, !property.choices.isEmpty {
            let baseline = saved ?? property.defaultValue
            let selection = Binding<Int?>(get: { edit.wrappedValue ?? baseline },
                                          set: { edit.wrappedValue = $0 == baseline ? nil : $0 })
            Picker(L10n.text(title), selection: selection) {
                if !property.choices.contains(where: { $0.key == baseline }) {
                    Text(baseline.map { L10n.text("ruleStoredValue", String($0)) } ?? L10n.text("recordingServerDefault"))
                        .tag(baseline)
                }
                ForEach(property.choices) { choice in Text(label(choice)).tag(Optional(choice.key)) }
            }
        }
    }

    private var profilePicker: some View {
        let saved = rule?.config_name ?? api.recordingDefaults.preferred(profiles)?.uuid ?? ""
        return Picker(L10n.text("recordingDVRProfile"), selection: binding($edits.profileID, saved: saved)) {
            if !profiles.contains(where: { $0.id == saved }) {
                Text(L10n.text(saved.isEmpty ? "recordingServerDefault" : "ruleStoredProfile")).tag(saved)
            }
            ForEach(profiles) { profile in
                Text(profile.name.isEmpty ? L10n.text("recordingDefaultProfile") : profile.name).tag(profile.id)
            }
        }
    }

    private func paddingLabel(_ choice: AutoTimerSchema.Choice) -> String {
        choice.key == 0 ? L10n.text("recordingServerDefault") : String(choice.key)
    }

    private func duplicateLabel(_ choice: AutoTimerSchema.Choice) -> String {
        switch choice.key {
        case 15: return L10n.text("ruleUseProfile")
        case 0: return L10n.text("ruleRecordAll")
        default: break
        }
        let key: String
        switch choice.key {
        case 14: key = "ruleUniqueEPG"
        case 1, 6: key = "ruleDifferentEpisode"
        case 7: key = "ruleDifferentTitle"
        case 2, 8: key = "ruleDifferentSubtitle"
        case 3, 9: key = "ruleDifferentDescription"
        case 12, 13: key = "ruleMonthly"
        case 4, 10: key = "ruleWeekly"
        case 5, 11: key = "ruleDaily"
        default: return choice.val
        }
        let local = (6...11).contains(choice.key) || choice.key == 13
        return L10n.text(local ? "ruleScopeLocal" : "ruleScopeAll", L10n.text(key))
    }
}
