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
    @Environment(\.workspaceAccent) private var accent
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage(LocalTimeshiftLimits.durationKey) private var bufferDuration = LocalTimeshiftLimits().duration
    @AppStorage(LocalTimeshiftLimits.storageKey) private var bufferStorage = LocalTimeshiftLimits().storage
    @AppStorage("showGuideLiveVideo") private var showGuideLiveVideo = true
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var tvDrawerLogosOnly = false
    @AppStorage(ChannelDisplayPreferences.guideLogosOnly) private var guideLogosOnly = false
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var updater: UpdateChecker
    @Environment(\.dismiss) private var dismiss
    @Binding private var requestedPage: SettingsPage?
    @State private var page: SettingsPage = .general
    @State private var addresses = ServerConnectionDraft()
    @State private var savedAddresses: ServerConnectionDraft?
    @State private var timeZoneID: String?
    @State private var serverName: String
    @State private var selectedServer: String?
    @State private var setup = false
    @State private var loadingCredentials = false
    @State private var confirmRemoval = false
    @State private var error: AppError?
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0
    @AppStorage("tvExternalChannelList") private var externalChannels = false
    @AppStorage(ChannelKeys.reversedKey) private var reverseChannelKeys = false
    private var monitor: Monitor { fleet.active }
    private var selectedMonitor: Monitor? { fleet.nodes.first { $0.id == selectedServer }?.monitor }

    init(fleet: ServerFleet, updater: UpdateChecker, requestedPage: Binding<SettingsPage?>) {
        self.fleet = fleet
        self.updater = updater
        _requestedPage = requestedPage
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
                    Image(systemName: "gearshape").foregroundStyle(Color(nsColor: accent.workspace.link))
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
                    case .recordings:
                        settingsPanel {
                            RecordingDefaultSettings(monitor: monitor, name: fleet.activeNode.profile.label).id(fleet.activeID)
                        }
                        settingsPanel { RecordingNotificationSettings() }
                        settingsPanel { CommercialSettingsView() }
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
                    do {
                        try fleet.save(id: selectedServer, name: serverName, addresses: addresses, timeZoneID: timeZoneID)
                        dismiss()
                    }
                    catch { self.error = .wrapping(error) }
                }.buttonStyle(WorkspaceButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(!addresses.primary.isValid || !addresses.primary.acceptsExternal(addresses.fallback) || loadingCredentials || !fleet.ready)
            }.padding(.horizontal, 18).padding(.vertical, 10).background(WorkspacePalette.chrome)
        }
        .frame(width: 620, height: 640)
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
        .sheet(isPresented: $setup) {
            ServerAssistant(draft: addresses.primary) { connection in
                if connection.isRemote { addresses.remote = connection }
                else { addresses.local = connection }
            }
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

    @AppStorage("restoreTVWindows") private var restoreWindows = false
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
            settingsPanel { AppearanceSettings() }
            settingsPanel { BrowserAppearanceSettings() }
            settingsPanel { PictureSettings() }
            settingsPanel { ChannelPreferencesPanel(fleet: fleet) }
            settingsPanel { ShortcutSettings() }
            settingsPanel { DesktopSettings(fleet: fleet) }
            settingsPanel {
                Text(L10n.text("channelSwitching")).font(.headline)
                NetworkBufferSettings()
                Toggle(L10n.text("preloadNextChannel"), isOn: Binding(
                    get: { monitor.preloadNextChannel }, set: fleet.setPreloadNextChannel
                ))
                .accessibilityIdentifier("preloadNextChannel")
                Text(L10n.text("preloadNextChannelNote")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L10n.text("preloadPrevious"), isOn: Binding(
                    get: { monitor.preloadPrevious }, set: { value in fleet.nodes.forEach { $0.monitor.preloadPrevious = value } }
                )).disabled(!monitor.preloadNextChannel)
                Toggle(L10n.text("restoreTVWindows"), isOn: $restoreWindows)
                Toggle(L10n.text("reverseChannelKeys"), isOn: $reverseChannelKeys)
                    .accessibilityIdentifier(ChannelKeys.reversedKey)
            }
            settingsPanel {
                SubtitleLanguageSettings(language: language.language)
            }
            settingsPanel {
                Text(L10n.text("timeshiftMode")).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Picker(L10n.text("timeshiftModeLabel"), selection: Binding(get: { monitor.timeshiftMode }, set: fleet.setTimeshiftMode)) {
                    ForEach(TimeshiftMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                Text(L10n.text("timeshiftModeNote")).font(.caption).foregroundStyle(.secondary)
                if fleet.ready, !monitor.connection.isRemote {
                    ServerTimeshiftSettings(serverName: fleet.activeNode.profile.label, connection: monitor.connection)
                        .id(fleet.activeID)
                }
                if monitor.timeshiftMode.allowsClient {
                    Form {
                        Picker(L10n.text("timeshiftMaxDuration"), selection: $bufferDuration) {
                            ForEach(LocalTimeshiftLimits.Duration.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker(L10n.text("timeshiftMaxStorage"), selection: $bufferStorage) {
                            ForEach(LocalTimeshiftLimits.Storage.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                    Text(L10n.text("timeshiftLimitsNote")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            settingsPanel {
                Text(L10n.text("settingsTVGuide")).font(.headline)
                VStack(alignment: .leading, spacing: 7) {
                    Toggle(L10n.text("exclusiveTVAudio"), isOn: Binding(
                        get: { fleet.tvWindows.exclusiveAudio }, set: { fleet.tvWindows.exclusiveAudio = $0 }
                    ))
                    Toggle(L10n.text("externalChannels"), isOn: $externalChannels)
                    Toggle(L10n.text("tvDrawerLogosOnly"), isOn: $tvDrawerLogosOnly)
                    Toggle(L10n.text("guideLogosOnly"), isOn: $guideLogosOnly)
                    Toggle(L10n.text("showGuideLiveVideo"), isOn: $showGuideLiveVideo)
                }
            }
        }
    }

    private static let serverTimeZones = TimeZone.knownTimeZoneIdentifiers.filter { $0 != "UTC" }.sorted()

    @ViewBuilder private var serverSettings: some View {
        settingsPanel {
            Button(L10n.text("setupAssistant")) { setup = true }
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
                Picker(L10n.text("serverTimeZone"), selection: $timeZoneID) {
                    Text(L10n.text("serverTimeZoneSystem", TimeZone.autoupdatingCurrent.identifier)).tag(nil as String?)
                    Text("UTC").tag(Optional("UTC"))
                    Divider()
                    ForEach(Self.serverTimeZones, id: \.self) { id in Text(id).tag(Optional(id)) }
                }.help(L10n.text("serverTimeZoneHelp"))
                Picker(L10n.text("serverAccessMode"), selection: $addresses.mode) {
                    Text(L10n.text("serverInternalOnly")).tag(ServerConnectionDraft.Mode.internalOnly)
                    Text(L10n.text("serverAutomatic")).tag(ServerConnectionDraft.Mode.automatic)
                    Text(L10n.text("serverExternalOnly")).tag(ServerConnectionDraft.Mode.externalOnly)
                }
            }.textFieldStyle(.roundedBorder)
            if addresses.mode == .automatic {
                Text(L10n.text("externalServerAddressHelp")).font(.caption).foregroundStyle(.secondary)
                if let selectedMonitor, selectedMonitor.connected, selectedMonitor.externalConnection != nil {
                    Text(L10n.text("activeServerAddress", selectedMonitor.connection.address))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .disabled(!fleet.ready || loadingCredentials)

        if addresses.mode != .externalOnly {
            addressPanel($addresses.local, saved: savedAddresses?.local)
        }
        if addresses.mode != .internalOnly {
            addressPanel($addresses.remote, saved: savedAddresses?.remote)
        }
        Text(L10n.text("credentialsNote")).font(.caption).foregroundStyle(.secondary)
    }

    private func addressPanel(_ connection: Binding<Connection>, saved: Connection?) -> some View {
        let remote = connection.wrappedValue.isRemote
        return settingsPanel {
            Text(L10n.text(remote ? "externalServerAddress" : "internalServerAddress"))
                .font(.headline).accessibilityAddTraits(.isHeader)
            if remote {
                let presets = fleet.nodes.filter { $0.id != selectedServer && $0.profile.remoteAccess == true }
                if !presets.isEmpty {
                    Menu(L10n.text("useSavedRemoteAddress")) {
                        ForEach(presets) { node in
                            Button(node.profile.label) { useRemotePreset(node.profile) }
                        }
                    }
                }
            }
            Form {
                TextField(L10n.text("serverAddress"), text: connection.address,
                          prompt: Text(remote ? "https://tv.example.com:8443" : "http://tvheadend.local:9981"))
                TextField(L10n.text("username"), text: connection.username)
                SecureField(L10n.text("password"), text: connection.password)
                Picker(L10n.text("authentication"), selection: connection.auth) {
                    Text("Digest").tag("digest")
                    Text("Basic").tag("basic")
                    if !remote { Text(L10n.text("noAuthentication")).tag("none") }
                }
                StreamingProfilePicker(draft: connection, savedConnection: saved)
                if remote && connection.wrappedValue.streamingProfile == nil {
                    Picker(L10n.text("hlsQuality"), selection: connection.hlsQuality) {
                        Text(L10n.text("streamProfileAutomatic")).tag(nil as HLSQuality?)
                        ForEach(HLSQuality.allCases, id: \.self) { quality in
                            Text(quality.title).tag(Optional(quality))
                        }
                    }
                }
            }.textFieldStyle(.roundedBorder)
            ServerConnectionTools(draft: connection)
                .id(selectedServer.map { $0 + (remote ? ".remote" : ".local") } ?? (remote ? "new.remote" : "new.local"))
            if remote && !connection.wrappedValue.isValid {
                Text(L10n.text("remoteConnectionRequired")).font(.caption).foregroundStyle(.secondary)
            }
        }.disabled(!fleet.ready || loadingCredentials)
    }

    private func useRemotePreset(_ profile: ServerProfile) {
        let server = selectedServer
        loadingCredentials = true
        Task {
            let connection = await Task.detached(priority: .userInitiated) { profile.connection() }.value
            guard selectedServer == server else { return }
            loadingCredentials = false
            addresses.remote = connection
        }
    }

    private var receptionSettings: some View {
        Group {
            settingsPanel { ReceptionSettingsPanel() }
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
        addresses = ServerConnectionDraft()
        savedAddresses = nil
        loadingCredentials = false
        error = nil
    }

    private func selectServer(_ id: String) {
        guard let node = fleet.nodes.first(where: { $0.id == id }) else { return }
        selectedServer = id
        timeZoneID = node.profile.timeZoneID
        serverName = node.profile.name
        error = nil
        let profile = node.profile
        let current = node.monitor.configuredConnection
        let primary = profile.matches(current) ? current : nil
        let fallback = primary == nil ? nil : node.monitor.externalConnection
        loadingCredentials = true
        savedAddresses = nil
        addresses = ServerConnectionDraft()
        Task {
            let draft = await Task.detached(priority: .userInitiated) {
                profile.settingsDraft(primary: primary, fallback: fallback)
            }.value
            guard selectedServer == id else { return }
            addresses = draft
            savedAddresses = draft
            loadingCredentials = false
            if UserDefaults.standard.string(forKey: "serverAddress") == nil,
               !UserDefaults.standard.bool(forKey: "offeredSetup"), fleet.ready, page == .server {
                UserDefaults.standard.set(true, forKey: "offeredSetup")
                setup = true
            }
        }
    }
}
