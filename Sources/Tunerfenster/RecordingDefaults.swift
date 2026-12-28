import SwiftUI

struct RecordingDefaults: Equatable {
    let profileID: String?
    let before: Int?
    let after: Int?

    init(server: String, store: UserDefaults = .standard) {
        let base = "dvr.\(server)."
        profileID = store.string(forKey: base + "profile")
        func minutes(_ field: String) -> Int? {
            let value = (store.object(forKey: base + field) as? Int) ?? -1
            if RecordingOptions.paddingRange.contains(value) { return value }
            let global = (store.object(forKey: "dvr." + field) as? Int) ?? -1
            return RecordingOptions.paddingRange.contains(global) ? global : nil
        }
        before = minutes("before")
        after = minutes("after")
    }

    func preferred(_ profiles: [RecordingProfile]) -> RecordingProfile? {
        profiles.first { $0.uuid == profileID && $0.usable } ?? RecordingProfile.preferred(in: profiles.filter(\.usable))
    }

    func options(_ profile: RecordingProfile, startsNow: Bool) -> RecordingOptions {
        .init(profileID: profile.uuid, preRoll: startsNow ? nil : before, postRoll: after)
    }
}

extension API {
    var recordingDefaults: RecordingDefaults { RecordingDefaults(server: serverID) }
}

struct RecordingDefaultSettings: View {
    @ObservedObject var monitor: Monitor
    let name: String
    @AppStorage("returnLiveAfterRecording") private var live = false
    @AppStorage("dvr.before") private var before = -1
    @AppStorage("dvr.after") private var after = -1
    @AppStorage private var localBefore: Int
    @AppStorage private var localAfter: Int
    @AppStorage private var profile: String
    @State private var profiles = [RecordingProfile]()
    @State private var error: AppError?

    init(monitor: Monitor, name: String) {
        self.monitor = monitor
        self.name = name
        let prefix = "dvr.\(monitor.profileID)."
        _localBefore = AppStorage(wrappedValue: -1, prefix + "before")
        _localAfter = AppStorage(wrappedValue: -1, prefix + "after")
        _profile = AppStorage(wrappedValue: "", prefix + "profile")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("dvrDefaults")).font(.headline)
            Toggle(L10n.text("returnLiveAfterRecording"), isOn: $live)
            Form {
                paddingRow("recordingPreRoll", $before)
                paddingRow("recordingPostRoll", $after)
            }
            Divider()
            Text(name).font(.headline)
            Form {
                Picker(L10n.text("recordingDVRProfile"), selection: $profile) {
                    Text(L10n.text("recordingServerDefault")).tag("")
                    if !profile.isEmpty, !profiles.contains(where: { $0.id == profile }) {
                        Text(L10n.text("ruleProfileUnavailable")).tag(profile)
                    }
                    ForEach(profiles) { item in
                        Text(item.name.isEmpty ? L10n.text("recordingDefaultProfile") : item.name).tag(item.uuid)
                    }
                }
                paddingRow("recordingPreRoll", $localBefore, local: true)
                paddingRow("recordingPostRoll", $localAfter, local: true)
            }
            if let error { Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: monitor.programmeAPI.map(ObjectIdentifier.init)) {
            profiles = []
            error = nil
            guard let api = monitor.programmeAPI, !api.connection.isRemote else { return }
            do {
                let items = try await api.recordingProfiles()
                if !Task.isCancelled { profiles = items.filter(\.usable) }
            } catch { if !Task.isCancelled { self.error = .wrapping(error) } }
        }
    }

    private func paddingRow(_ title: String, _ amount: Binding<Int>, local: Bool = false) -> some View {
        LabeledContent(L10n.text(title)) {
            Stepper(value: amount, in: -1...1440) {
                Text(amount.wrappedValue < 0 ? L10n.text(local ? "dvrInherited" : "recordingServerDefault")
                     : "\(amount.wrappedValue) min").monospacedDigit()
            }
        }
    }
}
