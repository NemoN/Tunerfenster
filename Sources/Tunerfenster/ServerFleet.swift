import Combine
import Foundation

struct ServerProfile: Codable, Equatable, Identifiable, Sendable {
    struct SavedAddress: Codable, Equatable, Sendable {
        let address: String
        let username: String
        let auth: String
        let streamingProfile: String?
        let hlsQuality: HLSQuality?

        init(_ connection: Connection) {
            address = connection.address
            username = connection.username
            auth = connection.auth
            streamingProfile = connection.streamingProfile
            hlsQuality = connection.hlsQuality
        }

        func connection(remote: Bool = true, passwordFor: (String) -> String = Keychain.load(account:)) -> Connection {
            Connection(address: address, username: username, password: passwordFor(address + "|" + username),
                       auth: auth, streamingProfile: streamingProfile, remoteAccess: remote ? true : nil, hlsQuality: hlsQuality)
        }
    }

    var id: String
    var name: String
    var address: String
    var username: String
    var auth: String
    var streamingProfile: String?
    var timeZoneID: String?
    var remoteAccess: Bool?
    var hlsQuality: HLSQuality?
    var externalAddress: SavedAddress?
    var inactiveAddress: SavedAddress?

    init(id: String = UUID().uuidString, name: String = "", connection: Connection, timeZoneID: String? = nil,
         externalConnection: Connection? = nil) {
        self.id = id; self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timeZoneID = timeZoneID
        self.streamingProfile = connection.streamingProfile
        self.remoteAccess = connection.remoteAccess
        self.hlsQuality = connection.hlsQuality
        externalAddress = externalConnection.map(SavedAddress.init)
        address = connection.address; username = connection.username; auth = connection.auth
    }

    init(id: String, name: String, addresses: ServerConnectionDraft, timeZoneID: String?) {
        self.init(id: id, name: name, connection: addresses.primary, timeZoneID: timeZoneID,
                  externalConnection: addresses.fallback)
        inactiveAddress = addresses.inactive.map(SavedAddress.init)
    }

    var label: String {
        if !name.isEmpty { return name }
        return URLComponents(string: address)?.host ?? address
    }

    var timerTimeZone: TimeZone { timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .autoupdatingCurrent }

    func connection(passwordFor: (String) -> String = Keychain.load(account:)) -> Connection {
        Connection(address: address, username: username,
                   password: passwordFor(address + "|" + username), auth: auth, streamingProfile: streamingProfile,
                   remoteAccess: remoteAccess, hlsQuality: hlsQuality)
    }

    func settingsDraft(primary: Connection? = nil, fallback: Connection? = nil,
                       passwordFor: (String) -> String = Keychain.load(account:)) -> ServerConnectionDraft {
        ServerConnectionDraft(primary: primary ?? connection(passwordFor: passwordFor),
                              external: fallback ?? externalAddress?.connection(passwordFor: passwordFor),
                              inactive: inactiveAddress?.connection(remote: remoteAccess != true, passwordFor: passwordFor))
    }

    func matches(_ connection: Connection) -> Bool {
        address == connection.address && username == connection.username
    }
}

struct ServerProfileStore {
    static let key = "tvheadendServersV1"
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> [ServerProfile] {
        guard let data = defaults.data(forKey: Self.key),
              let profiles = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return [] }
        return profiles
    }
    func save(_ profiles: [ServerProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

@MainActor
final class ServerFleet: ObservableObject {
    struct Node: Identifiable {
        var profile: ServerProfile
        let monitor: Monitor
        var id: String { profile.id }
    }
    struct Tile: Identifiable {
        let server: Node
        let tuner: Tuner
        var id: String { server.id + "\n" + tuner.id }
    }
    struct GuideStream {
        let serverID: String
        let monitor: Monitor
        let channel: Channel
    }

    @Published private(set) var nodes: [Node]
    @Published private(set) var activeID: String
    @Published private(set) var ready = false
    private var observers = [String: Set<AnyCancellable>]()
    private let store: ServerProfileStore
    private let persistSelection: (Connection) -> Void
    private var started = false
    lazy var tvWindows = TVWindows(fleet: self, defaults: store.defaults)
    private var globalPaused = false
    private var lastAudibleServerID: String?
    private var guideReturnServerID: String?
    var active: Monitor { nodes.first { $0.id == activeID }?.monitor ?? nodes[0].monitor }
    var activeNode: Node { nodes.first { $0.id == activeID } ?? nodes[0] }
    var hasMultipleServers: Bool { nodes.count > 1 }
    var recordingSources: [RecordingServerSource] {
        nodes.map { node in
            RecordingServerSource(id: node.id, name: node.profile.label,
                                  api: node.monitor.connected ? node.monitor.programmeAPI : nil,
                                  localScope: SelectionStore.scope(for: Connection(address: node.profile.address,
                                                                                 username: node.profile.username, password: "")),
                                  timeZone: node.profile.timerTimeZone,
                                  reception: PlanReception(inputs: node.monitor.tuners.map(\.input),
                                                           channels: node.monitor.channels, choices: node.monitor.choices))
        }
    }
    var tiles: [Tile] {
        nodes.filter { !$0.monitor.connection.isRemote }.flatMap { node in
            node.monitor.tunersByDisplayedInput.map { Tile(server: node, tuner: $0) }
        }
    }
    var guideTile: Tile? {
        guard active.viewingMode == .epg else { return nil }
        return nodes.lazy.compactMap { node in
            guard let id = node.monitor.guidePreviewID,
                  let tuner = node.monitor.tuners.first(where: { $0.id == id }),
                  node.monitor.preview(for: tuner) != nil else { return nil }
            return Tile(server: node, tuner: tuner)
        }.first
    }

    var guideChannelID: String? {
        guard let tile = guideTile, tile.server.id == activeID else { return nil }
        return tile.server.monitor.channel(for: tile.tuner)?.uuid
    }

    var guideStream: GuideStream? {
        guard let tile = guideTile, let channel = tile.server.monitor.channel(for: tile.tuner) else { return nil }
        return GuideStream(serverID: tile.server.id, monitor: tile.server.monitor, channel: channel)
    }

    func stopGuideStream() {
        guard let tile = guideTile else { return }
        if tile.server.monitor.audioID == tile.tuner.id { tile.server.monitor.toggleAudio(tile.tuner.id) }
        tile.server.monitor.setGuidePreview(nil)
    }

    func openGuideStreamInTV() {
        guard let tile = guideTile else { return }
        let guideServerID = activeID
        activate(tile.server.id)
        guard activeID == tile.server.id else { return }
        setMode(.tv, tvTunerID: tile.tuner.id)
        guideReturnServerID = guideServerID
    }

    func leaveZoom() {
        guard active.viewingMode == .tv, let guideReturnServerID else {
            setMode(.mosaic)
            return
        }
        setMode(.epg)
        activate(guideReturnServerID)
    }

    func playGuideChannel(_ channel: Channel) {
        guard active.viewingMode == .epg, active.connected, !active.paused else { return }
        let previous = guideTile
        if previous?.server.id == activeID, guideChannelID == channel.uuid { return }
        let preferredID = previous?.server.id == activeID ? previous?.tuner.id : nil
        guard let (tuner, choice) = ChannelPlayback.target(channel: channel, tuners: active.tuners,
                                                           choices: active.choices, preferredID: preferredID) else { return }
        let audible = previous.map { $0.server.monitor.audioID == $0.tuner.id } ?? true
        for node in nodes { node.monitor.setGuidePreview(node.id == activeID ? tuner.id : nil) }
        active.choose(choice, for: tuner)
        if audible && active.audioID != tuner.id { active.toggleAudio(tuner.id) }
    }

    init(store: ServerProfileStore = ServerProfileStore()) {
        self.store = store
        persistSelection = { $0.saveAsCurrent() }
        let monitor = Monitor()
        let profile = ServerProfile(id: "initial", connection: monitor.connection)
        nodes = [Node(profile: profile, monitor: monitor)]
        activeID = profile.id
        observe(nodes[0])
    }

    init(store: ServerProfileStore, nodes: [Node], activeID: String,
         persistSelection: @escaping (Connection) -> Void) {
        precondition(!nodes.isEmpty && nodes.contains { $0.id == activeID })
        self.store = store; self.nodes = nodes; self.activeID = activeID
        self.persistSelection = persistSelection
        ready = true
        for node in nodes { observe(node) }
    }

    func start() {
        guard !started else { return }
        started = true
        active.start(restoreProfile: { [store] current in
            store.load().first { $0.matches(current) }
        }) { [weak self] initial in self?.loadProfiles(current: initial) }
    }

    private func loadProfiles(current: Connection) {
        var profiles = store.load()
        let existing = profiles.first { $0.matches(current) }
        let selected = existing ?? ServerProfile(connection: current)
        if existing == nil { profiles.insert(selected, at: 0); store.save(profiles) }
        let primary = active
        nodes = profiles.map { profile in
            Node(profile: profile, monitor: profile.id == selected.id ? primary : Monitor())
        }
        activeID = selected.id
        observers.removeAll()
        for node in nodes {
            observe(node)
            guard node.id != selected.id else { continue }
            let profile = node.profile, monitor = node.monitor
            monitor.suspendPreviews(primary.viewingMode != .mosaic || profile.remoteAccess == true)
            Task { [weak self, weak monitor] in
                let addresses = await Task.detached(priority: .userInitiated) {
                    (profile.connection(), profile.externalAddress?.connection())
                }.value
                guard let self, let monitor, self.nodes.contains(where: { $0.id == profile.id && $0.monitor === monitor }) else { return }
                monitor.start(initialConnection: addresses.0, externalConnection: addresses.1, forceMosaic: true)
            }
        }
        ready = true
        tvWindows.restoreLayout()
    }

    private func observe(_ node: Node) {
        var subscriptions = Set<AnyCancellable>()
        let serverID = node.id
        node.monitor.profileID = serverID
        node.monitor.recordings.openLive = { [weak self] channel in
            guard let self, self.activeID == serverID else { return false }
            return self.watchChannel(channel, on: serverID)
        }
        node.monitor.timerZone = node.profile.timerTimeZone
        node.monitor.tvWindows = tvWindows
        node.monitor.recordings.$selected.map { $0?.id }.removeDuplicates().sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        node.monitor.recordings.$muted.removeDuplicates().dropFirst().sink { [weak self] muted in
            if !muted { self?.tvWindows.takeAudio(nil) }
        }.store(in: &subscriptions)
        node.monitor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        node.monitor.$connection.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateInactivePreviews() }
        }.store(in: &subscriptions)
        node.monitor.$audioID.dropFirst().sink { [weak self, weak monitor = node.monitor] id in
            guard id != nil, let self, let monitor else { return }
            self.tvWindows.takeAudio(nil)
            self.lastAudibleServerID = serverID
            DispatchQueue.main.async { [weak self, weak monitor] in
                guard let self, let monitor, monitor.audioID != nil else { return }
                for other in self.nodes where other.monitor !== monitor {
                    other.monitor.muteLiveAudio()
                }
            }
        }.store(in: &subscriptions)
        observers[node.id] = subscriptions
    }

    func setMode(_ mode: ViewingMode, tvTunerID: String? = nil) {
        guard active.supportedViewingModes.contains(mode) else { return }
        if mode != .tv || active.viewingMode != .tv { guideReturnServerID = nil }
        if mode == .epg && active.viewingMode != .epg {
            let audible = nodes.lazy.compactMap { node -> Tile? in
                guard let id = node.monitor.audioID,
                      let tuner = node.monitor.tuners.first(where: { $0.id == id }),
                      node.monitor.preview(for: tuner) != nil else { return nil }
                return Tile(server: node, tuner: tuner)
            }.first
            let television = active.viewingMode == .tv ? active.focusedID.flatMap { id in
                active.tuners.first(where: { $0.id == id && active.preview(for: $0) != nil })
                    .map { Tile(server: activeNode, tuner: $0) }
            } : nil
            let retained = television ?? audible
            for node in nodes { node.monitor.setGuidePreview(node.id == retained?.server.id ? retained?.tuner.id : nil) }
        }
        active.setViewingMode(mode, tvTunerID: tvTunerID)
        updateInactivePreviews()
        if mode != .epg {
            for node in nodes { node.monitor.setGuidePreview(nil) }
        }
    }

    func activate(_ id: String) {
        guard ready, id != activeID, let target = nodes.first(where: { $0.id == id }),
              target.profile.matches(target.monitor.configuredConnection) else { return }
        let old = active, mode = old.viewingMode
        if mode == .mosaic { old.focus(nil) }
        else { old.setViewingMode(.mosaic, preservingGuidePreview: mode == .epg) }
        activeID = id
        target.monitor.suspendPreviews(false)
        if target.monitor.viewingMode != mode { target.monitor.setViewingMode(mode) }
        persistSelection(target.monitor.configuredConnection)
        updateInactivePreviews()
    }

    private func updateInactivePreviews() {
        for node in nodes where node.id != activeID {
            node.monitor.suspendPreviews(active.viewingMode != .mosaic || node.profile.remoteAccess == true ||
                                         node.monitor.connection.isRemote)
        }
    }

    func focus(_ tile: Tile) {
        activate(tile.server.id)
        guard activeID == tile.server.id else { return }
        active.focus(tile.tuner.id)
    }

    func openInTV(_ tile: Tile) {
        activate(tile.server.id)
        guard activeID == tile.server.id else { return }
        setMode(.tv, tvTunerID: tile.tuner.id)
    }

    func watch(_ reminder: ProgrammeReminder) -> Bool {
        watchChannel(reminder.channelID, on: reminder.serverID)
    }

    func watchChannel(_ channelID: String, on serverID: String) -> Bool {
        guard ready, let node = nodes.first(where: { $0.id == serverID }),
              node.monitor.connected,
              let channel = node.monitor.channels.first(where: { $0.uuid == channelID && $0.enabled != false }),
              ChannelPlayback.target(channel: channel, tuners: node.monitor.tuners, choices: node.monitor.choices,
                                     preferredID: node.monitor.focusedID) != nil else { return false }
        activate(node.id)
        guard activeID == node.id else { return false }
        if active.paused { togglePause() }
        setMode(.tv)
        active.playTVChannel(channel)
        return true
    }

    func togglePause() {
        if active.viewingMode == .tv, !active.paused {
            if let id = active.focusedID { active.player(for: id).toggleTimeshiftPause() }
            return
        }
        globalPaused = !active.paused
        for node in nodes where node.monitor.paused != globalPaused { node.monitor.togglePause() }
    }

    func toggleMute() {
        if active.viewingMode == .recordings { active.toggleMute(); return }
        if let audible = nodes.first(where: { $0.monitor.audioID != nil }) {
            audible.monitor.toggleMute()
            return
        }
        let previous = nodes.first { $0.id == lastAudibleServerID }?.monitor ?? active
        previous.toggleMute()
        if nodes.allSatisfy({ $0.monitor.audioID == nil }) {
            nodes.first { node in
                node.monitor !== previous && node.monitor.playbackTuners.contains { node.monitor.preview(for: $0) != nil }
            }?.monitor.toggleMute()
        }
    }

    func followAll() { nodes.forEach { $0.monitor.followAll() } }
    func occupyAll() { nodes.forEach { $0.monitor.occupyAllTuners() } }
    func setTimeshiftMode(_ mode: TimeshiftMode) { nodes.forEach { $0.monitor.setTimeshiftMode(mode) } }
    func setPreloadNextChannel(_ value: Bool) { nodes.forEach { $0.monitor.setPreloadNextChannel(value) } }
    func setPollingSeconds(_ seconds: Int) { nodes.forEach { $0.monitor.setPollingSeconds(seconds) } }
    func refreshAll() {
        for node in nodes { Task { await node.monitor.refresh(reloadCatalog: true) } }
    }

    func save(id: String?, name: String, addresses: ServerConnectionDraft, timeZoneID: String?) throws {
        let connection = addresses.primary
        let externalConnection = addresses.fallback
        guard ready else { throw AppError.message("serversLoading") }
        guard connection.isValid else {
            throw AppError.message(connection.isRemote ? "remoteConnectionRequired" : "invalidAddressInput")
        }
        guard connection.acceptsExternal(externalConnection) else { throw AppError.message("invalidExternalAddress") }
        let scope = SelectionStore.scope(for: connection)
        guard !nodes.contains(where: { node in
            let saved = Connection(address: node.profile.address, username: node.profile.username, password: "", auth: node.profile.auth)
            return node.id != id && SelectionStore.scope(for: saved) == scope
        }) else {
            throw AppError.message("duplicateServer")
        }
        if UserDefaults.standard.string(forKey: "serverAddress") == nil, active.configuredConnection.baseURL != nil {
            try active.configuredConnection.save()
        }
        let profile = ServerProfile(id: id ?? UUID().uuidString, name: name, addresses: addresses, timeZoneID: timeZoneID)
        if let inactive = addresses.inactive, !inactive.password.isEmpty {
            try inactive.savePassword()
        }
        if let id, let index = nodes.firstIndex(where: { $0.id == id }) {
            let node = nodes[index]
            if connection != node.monitor.configuredConnection || externalConnection != node.monitor.externalConnection {
                try node.monitor.apply(connection, externalConnection: externalConnection, asCurrent: id == activeID)
                tvWindows.close(for: node.monitor)
            }
            nodes[index].profile = profile
            node.monitor.timerZone = profile.timerTimeZone
        } else {
            try externalConnection?.savePassword()
            try connection.savePassword()
            let node = Node(profile: profile, monitor: Monitor())
            nodes.append(node); observe(node)
            node.monitor.suspendPreviews(active.viewingMode != .mosaic || connection.isRemote)
            if globalPaused { node.monitor.togglePause() }
            node.monitor.start(initialConnection: connection, externalConnection: externalConnection, forceMosaic: true)
        }
        store.save(nodes.map(\.profile))
    }

    func remove(_ id: String) {
        guard ready, nodes.count > 1, let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        if id == activeID, let next = nodes.first(where: { $0.id != id }) { activate(next.id) }
        guard activeID != id else { return }
        let node = nodes.remove(at: index)
        observers[id] = nil
        ProgrammeReminders.shared.removeServer(id)
        tvWindows.close(for: node.monitor)
        node.monitor.shutdown()
        node.monitor.history.remove()
        store.save(nodes.map(\.profile))
    }

    func shutdown() {
        tvWindows.saveLayout()
        nodes.forEach { tvWindows.close(for: $0.monitor); $0.monitor.shutdown() }
        guideReturnServerID = nil
        started = false; ready = false
    }
}

struct ChannelPlayback {
    static func target(channel: Channel, tuners: [Tuner], choices: [StreamChoice], preferredID: String?) -> (Tuner, StreamChoice)? {
        let available = choices.filter { $0.mapped && $0.plays(channel) }
        let ordered = tuners.sorted {
            if ($0.id == preferredID) != ($1.id == preferredID) { return $0.id == preferredID }
            return ($0.input.subs ?? 0) < ($1.input.subs ?? 0)
        }
        for tuner in ordered {
            if let choice = available.first(where: { $0.matches(input: tuner.input) }) { return (tuner, choice) }
        }
        return nil
    }
}
