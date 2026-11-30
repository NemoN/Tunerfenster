import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, server, reception, recordings, updates
    var id: Self { self }
    var title: String {
        switch self {
        case .general: return L10n.text("settingsGeneral")
        case .server: return L10n.text("settingsServer")
        case .reception: return L10n.text("settingsReception")
        case .recordings: return L10n.text("recordingsMode")
        case .updates: return L10n.text("settingsUpdates")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .server: return "server.rack"
        case .reception: return "antenna.radiowaves.left.and.right"
        case .recordings: return "rectangle.stack.badge.play"
        case .updates: return "arrow.down.circle"
        }
    }
}

struct ConnectionView: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage("showGuideLiveVideo") private var showGuideLiveVideo = true
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var tvDrawerLogosOnly = false
    @AppStorage(ChannelDisplayPreferences.guideLogosOnly) private var guideLogosOnly = false
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var updater: UpdateChecker
    @Environment(\.dismiss) private var dismiss
    @Binding private var requestedPage: SettingsPage?
    @State private var page: SettingsPage = .general
    @State private var draft: Connection
    @State private var timeZoneID: String?
    @State private var serverName: String
    @State private var selectedServer: String?
    @State private var loadingCredentials = false
    @State private var confirmRemoval = false
    @State private var error: AppError?
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0
    @AppStorage("tvExternalChannelList") private var externalChannels = false
    private var monitor: Monitor { fleet.active }

    init(fleet: ServerFleet, updater: UpdateChecker, requestedPage: Binding<SettingsPage?>) {
        self.fleet = fleet
        self.updater = updater
        _requestedPage = requestedPage
        _draft = State(initialValue: fleet.active.connection)
        _timeZoneID = State(initialValue: fleet.activeNode.profile.timeZoneID)
        _serverName = State(initialValue: fleet.activeNode.profile.name)
        _selectedServer = State(initialValue: fleet.activeID)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 13) {
                Label {
                    Text(L10n.text("settings"))
                } icon: {
                    Image(systemName: "gearshape").foregroundStyle(Color(nsColor: WorkspacePalette.blue))
                }
                    .font(.system(size: 20, weight: .bold))
                HStack(spacing: 3) {
                    ForEach(SettingsPage.allCases) { item in
                        WorkspaceTab(title: item.title, symbol: item.symbol, selected: page == item,
                                     horizontalInset: 9) { page = item }
                    }
                }
            }.padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading).background(WorkspacePalette.chrome)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch page {
                    case .general: generalSettings
                    case .server: serverSettings
                    case .reception: receptionSettings
                    case .recordings: settingsPanel { CommercialSettingsView() }
                    case .updates: settingsPanel { UpdateSettingsView(updater: updater) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.id(page)
            Divider()
            HStack(spacing: 10) {
                if let error {
                    Text(error.localizedDescription).font(.callout).foregroundStyle(ThemeColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(L10n.text("cancel")) { dismiss() }
                    .buttonStyle(WorkspaceButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L10n.text("connect")) {
                    do { try fleet.save(id: selectedServer, name: serverName, connection: draft, timeZoneID: timeZoneID); dismiss() }
                    catch { self.error = .wrapping(error) }
                }.buttonStyle(WorkspaceButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(draft.baseURL == nil || loadingCredentials || !fleet.ready)
            }.padding(.horizontal, 18).padding(.vertical, 10).background(WorkspacePalette.chrome)
        }
        .frame(width: 620, height: 462)
        .lineLimit(nil).foregroundStyle(Color(nsColor: WorkspacePalette.ink))
        .background(Color(nsColor: WorkspacePalette.canvas))
        .onAppear {
            selectServer(fleet.activeID)
            page = requestedPage ?? (fleet.active.connected ? .general : .server)
            requestedPage = nil
        }
        .onChange(of: requestedPage) { _, target in
            if let target { page = target; requestedPage = nil }
        }
        .onChange(of: fleet.ready) { _, ready in
            if ready && selectedServer == "initial" { selectServer(fleet.activeID) }
        }
        .alert(L10n.text("removeServerTitle"), isPresented: $confirmRemoval) {
            Button(L10n.text("removeServer"), role: .destructive) {
                if let selectedServer { fleet.remove(selectedServer) }
                selectServer(fleet.activeID)
            }
            Button(L10n.text("cancel"), role: .cancel) {}
        } message: { Text(L10n.text("removeServerMessage")) }
    }

    private func settingsPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13).recordingPanel()
    }

    private var generalSettings: some View {
        Group {
            settingsPanel {
                Text(L10n.text("settingsLanguageAppearance")).font(.headline)
                Form {
                    Picker(L10n.text("language"), selection: $language.language) {
                        ForEach(AppLanguage.allCases) { option in LanguageOption(language: option).tag(option) }
                    }
                    .help(L10n.text("languageNote"))
                    Picker(L10n.text("appearance"), selection: $appearance) {
                        ForEach(AppAppearance.allCases) { option in Text(option.title).tag(option) }
                    }
                    .help(L10n.text("appearanceNote"))
                    Picker(L10n.text("clockFormat"), selection: $clockFormat) {
                        Text(L10n.text("clockFormat24")).tag(ClockFormat.twentyFourHour)
                        Text(L10n.text("clockFormat12")).tag(ClockFormat.twelveHour)
                    }
                }
            }
            settingsPanel {
                Text(L10n.text("settingsTVGuide")).font(.headline)
                VStack(alignment: .leading, spacing: 7) {
                    Toggle(L10n.text("externalChannels"), isOn: $externalChannels)
                    Toggle(L10n.text("tvDrawerLogosOnly"), isOn: $tvDrawerLogosOnly)
                    Toggle(L10n.text("guideLogosOnly"), isOn: $guideLogosOnly)
                    Toggle(L10n.text("showGuideLiveVideo"), isOn: $showGuideLiveVideo)
                }
            }
        }
    }

    private static let serverTimeZones = TimeZone.knownTimeZoneIdentifiers.filter { $0 != "UTC" }.sorted()

    private var serverSettings: some View {
        settingsPanel {
            HStack {
                Picker(L10n.text("serverList"), selection: Binding(get: { selectedServer ?? "new" }, set: selectServer)) {
                    ForEach(fleet.nodes) { node in Text(node.profile.label).tag(node.id) }
                    if selectedServer == nil { Text(L10n.text("newServer")).tag("new") }
                }
                Button { addServer() } label: { Image(systemName: "plus") }
                    .help(L10n.text("addServer")).accessibilityLabel(L10n.text("addServer"))
                Button { confirmRemoval = true } label: { Image(systemName: "minus") }
                    .disabled(selectedServer == nil || fleet.nodes.count < 2)
                    .help(L10n.text("removeServer")).accessibilityLabel(L10n.text("removeServer"))
            }.disabled(!fleet.ready)
            Form {
                TextField(L10n.text("serverName"), text: $serverName)
                TextField(L10n.text("serverAddress"), text: $draft.address, prompt: Text("http://tvheadend.local:9981"))
                TextField(L10n.text("username"), text: $draft.username)
                SecureField(L10n.text("password"), text: $draft.password)
                Picker(L10n.text("authentication"), selection: $draft.auth) {
                    Text("Digest").tag("digest")
                    Text("Basic").tag("basic")
                    Text(L10n.text("noAuthentication")).tag("none")
                }
                Picker(L10n.text("serverTimeZone"), selection: $timeZoneID) {
                    Text(L10n.text("serverTimeZoneSystem", TimeZone.autoupdatingCurrent.identifier)).tag(nil as String?)
                    Text("UTC").tag(Optional("UTC"))
                    Divider()
                    ForEach(Self.serverTimeZones, id: \.self) { id in Text(id).tag(Optional(id)) }
                }.help(L10n.text("serverTimeZoneHelp"))
            }.textFieldStyle(.roundedBorder).disabled(!fleet.ready)
            Text(L10n.text("credentialsNote"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var receptionSettings: some View {
        Group {
            settingsPanel { PollingSettingsView(monitor: monitor) }
            settingsPanel {
                HStack {
                    Text(L10n.text("bandSwitchMHz"))
                    TextField("11700", value: $switchMHz, format: .number.grouping(.never).precision(.fractionLength(0...3)))
                        .textFieldStyle(.roundedBorder).frame(width: 100)
                        .onChange(of: switchMHz) { _, value in
                            if !value.isFinite || value < 1000 || value > 100000 { switchMHz = 11700 }
                        }
                }
                Text(L10n.text("bandSwitchNote")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func addServer() {
        selectedServer = nil
        timeZoneID = nil
        serverName = ""
        draft = Connection(address: "", username: "", password: "")
        loadingCredentials = false
        error = nil
    }

    private func selectServer(_ id: String) {
        guard let node = fleet.nodes.first(where: { $0.id == id }) else { return }
        selectedServer = id
        timeZoneID = node.profile.timeZoneID
        serverName = node.profile.name
        error = nil
        if node.monitor.connection.address == node.profile.address && node.monitor.connection.username == node.profile.username {
            draft = node.monitor.connection
            loadingCredentials = false
        } else {
            let profile = node.profile
            draft = Connection(address: profile.address, username: profile.username, password: "", auth: profile.auth)
            loadingCredentials = true
            Task {
                let connection = await Task.detached(priority: .userInitiated) { profile.connection() }.value
                guard selectedServer == id else { return }
                draft = connection
                loadingCredentials = false
            }
        }
    }
}
