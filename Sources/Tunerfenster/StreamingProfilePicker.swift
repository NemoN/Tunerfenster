import SwiftUI

struct StreamingProfilePicker: View {
    @Binding var draft: Connection
    let savedConnection: Connection?
    @State private var profiles = [StreamingProfile]()
    @State private var loaded = false
    @State private var loading = false
    @State private var error: AppError?

    // Changing the selected profile does not change which profiles this account can use.
    private func account(_ connection: Connection) -> Connection {
        var result = connection
        result.streamingProfile = nil
        result.hlsQuality = nil
        return result
    }

    private var profileNote: String {
        if let id = draft.streamingProfile {
            guard let selected = profiles.first(where: { $0.id == id }) else {
                return L10n.text(loaded ? "profileNoteUnavailable" : "profileNoteReload")
            }
            return selected.explanation
        }
        if draft.isRemote {
            if loaded && StreamingProfile.remoteSelection(id: nil, from: profiles) == nil {
                return L10n.text("profileNoteDefaultMissing", StreamingProfile.remoteDefaultName)
            }
            return L10n.text(draft.hlsQuality == nil ? "profileNoteAdaptiveDefault" : "profileNoteFixedHLS")
        }
        return L10n.text("profileNoteAutomatic")
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Picker(L10n.text("streamProfile"), selection: $draft.streamingProfile) {
                    Text(draft.isRemote ? L10n.text("remoteProfileDefault", StreamingProfile.remoteDefaultName) :
                            L10n.text("streamProfileAutomatic")).tag(nil as String?)
                    ForEach(profiles) { profile in Text(profile.name).tag(Optional(profile.id)) }
                    if let id = draft.streamingProfile, !profiles.contains(where: { $0.id == id }) {
                        Text(L10n.text(loaded ? "streamProfileUnavailable" : "streamProfileSaved")).tag(Optional(id))
                    }
                }
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loading || draft.baseURL == nil)
                    .help(L10n.text("streamProfilesLoad")).accessibilityLabel(L10n.text("streamProfilesLoad"))
            }
            Text(profileNote)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error { Text(error.localizedDescription).font(.caption).foregroundStyle(ThemeColors.warning) }
        }
        .task(id: account(draft)) {
            profiles = []; error = nil; loaded = false; loading = false
            guard let savedConnection, account(savedConnection) == account(draft), draft.baseURL != nil else { return }
            await load()
        }

    }

    @MainActor private func load() async {
        let connection = account(draft)
        let api = API(connection: connection)
        loading = true
        defer { api.close(); if account(draft) == connection { loading = false } }
        do {
            let entries = try await api.streamingProfiles()
            guard !Task.isCancelled, account(draft) == connection else { return }
            profiles = entries; loaded = true; error = nil
        } catch {
            guard !Task.isCancelled, account(draft) == connection else { return }
            self.error = error is URLError ? .message("managementDisconnected") : .wrapping(error)
        }
    }
}
