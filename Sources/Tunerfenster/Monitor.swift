import Network
import SwiftUI

private struct InternalStatus {
    let inputs: [Input]
    let subscriptions: [Subscription]
}

private struct InternalCatalog {
    let channels: [Channel]
    let services: [Service]
    let multiplexes: [Multiplex]
    let warning: AppError?
    let fetchedAt: Date
}

@MainActor private struct PreparedPlayback {
    let tunerID: String
    let path: String
    let player: Playback
}

@MainActor
final class Monitor: ObservableObject {
    @Published var connection = Connection(address: "http://tvheadend.local:9981", username: "", password: "")
    @Published var tuners = [Tuner]() {
        didSet {
            cachedDisplayTuners = nil
            invalidateTunerPresentation()
        }
    }
    @Published var error: AppError?
    @Published var catalogWarning: AppError?
    @Published var connected = false { didSet { invalidateTunerPresentation() } }
    @Published var paused = false { didSet { invalidateTunerPresentation() } }
    @Published var loading = true
    @Published var lastUpdate: Date?
    @Published private(set) var timeshiftMode: TimeshiftMode
    @Published private(set) var preloadNextChannel: Bool
    @Published private(set) var pollingSeconds: Int
    @Published var audioID: String?
    @Published private(set) var guidePreviewID: String?
    @Published private(set) var viewingMode: ViewingMode = .mosaic { didSet { invalidateTunerPresentation() } }
    @Published private(set) var focusedID: String? { didSet { invalidateTunerPresentation() } }
    @Published private(set) var programme: ProgrammeSchedule?
    @Published private(set) var programmeError: AppError?
    @Published private(set) var programmeLoading = false
    private(set) var guideSession = GuideSession()
    @Published var guideRefreshID = UUID()
    @Published private(set) var channelIconRevision = 0
    @Published var selected = [String: Int]()
    @Published private(set) var manual = [String: StreamChoice]() { didSet { invalidateTunerPresentation() } }
    @Published private(set) var savedManual = [String: String]() { didSet { invalidateTunerPresentation() } }
    @Published private(set) var choices = [StreamChoice]() { didSet { navigationCache = nil } }
    @Published private(set) var receptionWarning: AppError?
    @Published private(set) var tunerAllocation: TunerAllocation?
    weak var tvWindows: TVWindows?
    @Published private var detachedTiles = [String: String]()

    func isDetached(_ tuner: Tuner) -> Bool {
        guard viewingMode == .mosaic, focusedID != tuner.id, let path = detachedTiles[tuner.id] else { return false }
        return preview(for: tuner)?.path == path
    }

    func setDetached(_ path: String?, for id: String) {
        detachedTiles[id] = path
        if let path, viewingMode == .mosaic, let tuner = tuners.first(where: { $0.id == id }),
           preview(for: tuner)?.path == path, audioID == id { muteLiveAudio() }
        requestReconciliation()
    }

    let recorder = Recorder()
    let recordings: RecordingLibrary
    private var multiplexes = [Multiplex]()
    private(set) var subscriptions = [Subscription]() { didSet { invalidateTunerPresentation() } }
    private var previewsSuspended = false
    private var cachedTunerPresentation: TunerPresentation?
    private var cachedDisplayTuners: [Tuner]?
    private var cachedTunerUsage: [TunerUsage]?
    private var players = [String: Playback]()
    let history = ReceptionHistory()
    var profileID = "" {
        didSet {
            history.configure(profileID)
            if oldValue != profileID { reloadChannelLibrary() }
        }
    }
    @Published private(set) var channelLibrary = ChannelLibrary()

    func reloadChannelLibrary() {
        channelLibrary = .read(server: profileID, from: preferences)
        navigationCache = nil
        channelIconRevision += 1
        if tvGroup.hasPrefix("local-") && !channelLibrary.groups.contains(where: { $0.id == tvGroup }) { tvGroup = "" }
    }

    func saveChannelLibrary(_ value: ChannelLibrary) {
        preferences.set(try? JSONEncoder().encode(value), forKey: ChannelLibrary.key(profileID))
        reloadChannelLibrary()
        updatePreload()
    }

    func applyLayout(_ layout: ChannelLibrary.Layout) {
        savedManual = layout.assignments
        resolveSelections()
        preferences.set(layout.columns, forKey: "preferredColumns")
        saveSelections()
        focus(nil)
        requestReconciliation()
    }
    var timerZone = TimeZone.autoupdatingCurrent
    @Published var tvGroup = "" {
        didSet { if oldValue != tvGroup { updatePreload() } }
    }
    @Published private(set) var tvChannelOrder = TVChannelOrder.recent {
        didSet { navigationCache = nil }
    }

    func setTVChannelOrder(_ order: TVChannelOrder) {
        guard order != tvChannelOrder else { return }
        tvChannelOrder = order
        saveViewingState()
        updatePreload()
    }

    @Published var preloadPrevious = false {
        didSet { preferences.set(preloadPrevious, forKey: "preloadPrevious"); updatePreload() }
    }
    private let previousLoader = ChannelPreloader()
    private let preloader = ChannelPreloader()
    private var api: API?
    var programmeAPI: API? { api }
    private let makeAPI: (Connection) -> API
    private var preferredConnection: Connection?
    private(set) var externalConnection: Connection?
    var configuredConnection: Connection { preferredConnection ?? connection }
    private static let internalCheckInterval = 2
    private static let internalCheckTimeout: TimeInterval = 2.5
    private var nextInternalCheck = Date.distantPast
    private var networkMonitor: NWPathMonitor?
    private var internalCatalog: InternalCatalog?
    private var playbackToRestore: (channelID: String, audible: Bool)?
    private var polling: Task<Void, Never>?
    private var pollingSleep: Task<Void, Never>?
    private let preferences: UserDefaults
    private var refreshing = false
    private var generation = UUID()
    private var playbackRevision = UUID()
    private var lastTVTunerID: String?
    private var guideTimeshiftTunerID: String?
    private var pendingViewingInteraction = false
    private var pendingAudioInteraction = false
    private var suppressAutomaticAudio = false
    private var preferredAudioID: String?
    private var services = [Service]()
    private(set) var channels = [Channel]()
    private var catalogDate = Date.distantPast
    private var profileCatalog: (api: API, profiles: [StreamingProfile], expires: Date)?
    private let selectionStore: SelectionStore
    @Published private(set) var watchedChannels = [String]()
    @Published private(set) var frequentChannels = [String]()
    private var watchSession = ChannelWatchSession()
    private var channelVisits = [ChannelWatchVisit]()
    private var selectionScope: String?
    private var focusedAudioPath: String?
    private var programmeTask: Task<Void, Never>?
    private var programmeRequest: String?
    private let channelIcons = NSCache<NSURL, NSImage>()

    init(selectionStore: SelectionStore = SelectionStore(), preferences: UserDefaults = .standard,
         makeAPI: @escaping (Connection) -> API = { API(connection: $0) }) {
        self.selectionStore = selectionStore
        self.preferences = preferences
        self.makeAPI = makeAPI
        recordings = RecordingLibrary(preferences: preferences)
        timeshiftMode = TimeshiftMode.load(from: preferences)
        preloadPrevious = preferences.bool(forKey: "preloadPrevious")
        preloadNextChannel = preferences.bool(forKey: ChannelPreloader.preferenceKey)
        pollingSeconds = PollingInterval.load(from: preferences)
        preloader.changed = { [weak self] in self?.objectWillChange.send() }
        previousLoader.changed = preloader.changed
        recordings.didDelete = { [weak self] uuid in self?.recorder.forgetRecording(uuid: uuid) }
        recordings.didUpdateLocalProgress = { progress, id, scope in
            OfflineRecordings.shared.saveProgress(progress, recordingID: id, scope: scope)
        }
        channelIcons.countLimit = 32
        channelIcons.totalCostLimit = 8_000_000
    }

    var liveCount: Int { playbackTuners.filter { preview(for: $0) != nil }.count + [preloader.player, previousLoader.player].compactMap { $0 }.count }
    var supportedViewingModes: [ViewingMode] { connection.isRemote ? [.tv, .epg] : ViewingMode.allCases }
    var streamPlayers: [Playback] {
        let additional = tvWindows?.sessions.filter { $0.monitor === self }.map(\.player) ?? []
        return Array(players.values) + [recordings.playback] + additional + [preloader.player, previousLoader.player].compactMap { $0 }
    }
    var busyTunerCount: Int { tuners.filter { ($0.input.subs ?? 0) > 0 }.count }
    var displayTuners: [Tuner] {
        if let cachedDisplayTuners { return cachedDisplayTuners }
        let ordered = Tuner.sortedForDisplay(tuners)
        cachedDisplayTuners = ordered
        return ordered
    }
    var tunersByDisplayedInput: [Tuner] {
        let ordered = displayTuners
        let headers = tunerPresentation.headers
        // A tile can display another physical input after TVHeadend routes a stream.
        let tilesByHeader = Dictionary(ordered.map { (headers[$0.id] ?? $0.id, $0) },
                                       uniquingKeysWith: { first, _ in first })
        return ordered.map { tilesByHeader[$0.id] ?? $0 }
    }
    var tunerUsage: [TunerUsage] {
        if let cachedTunerUsage { return cachedTunerUsage }
        let result = TunerUsage.overview(tuners: displayTuners, subscriptions: subscriptions)
        cachedTunerUsage = result
        return result
    }
    var recordingInputIDs: Set<String> {
        guard connected, !paused else { return [] }
        return Set(tunerUsage.filter(\.isRecording).map(\.id))
    }
    func recordingStartedAt(for event: Programme) -> Date? {
        recorder.startedAt(for: event, subscriptions: subscriptions,
                           channelName: channels.first { $0.uuid == event.channelUuid }?.name)
    }
    var epgCount: Int { tuners.filter { headerTuner(for: $0).hasEPG && preview(for: $0) == nil }.count }

    var playbackTuners: [Tuner] {
        let visible = visibleTuners
        return detachedTiles.isEmpty ? visible : visible.filter { !isDetached($0) }
    }

    // Resolve the mosaic layout before excluding detached previews. Following
    // a service depends on that layout, including its current tuner mapping.
    private var visibleTuners: [Tuner] {
        if previewsSuspended || viewingMode == .epg {
            guard let guidePreviewID else { return [] }
            return tuners.filter { $0.id == guidePreviewID }
        }
        switch viewingMode {
        case .mosaic: return tuners
        case .tv: return tuners.filter { $0.id == focusedID }
        case .epg, .recordings: return []
        }
    }

    func setViewingMode(_ requestedMode: ViewingMode, tvTunerID: String? = nil, preservingGuidePreview: Bool = false) {
        let mode = supportedViewingModes.contains(requestedMode) ? requestedMode : .tv
        let previousMode = viewingMode
        let previousGuideID = guidePreviewID
        let leavingTV = previousMode == .tv && (mode == .mosaic || mode == .epg)
        let previousTVPath = leavingTV ? focusedPreviewPath : nil
        if mode == .epg, viewingMode != .epg, guidePreviewID == nil {
            let candidate = viewingMode == .tv ? focusedID : audioID
            if let candidate, let tuner = tuners.first(where: { $0.id == candidate }), preview(for: tuner) != nil {
                guidePreviewID = candidate
            }
        }
        let retainedAudio = mode == .epg && guidePreviewID == audioID ? audioID : nil
        if mode != .epg && previousMode == .epg && !preservingGuidePreview {
            guidePreviewID = nil
            guideTimeshiftTunerID = nil
        }
        if mode != .mosaic { tunerAllocation = nil }
        recordings.setActive(mode == .recordings)
        if mode == .tv, let tvTunerID { lastTVTunerID = tvTunerID }
        if mode == .tv, previousMode == .epg, let previousGuideID, lastTVTunerID == previousGuideID {
            suppressAutomaticAudio = audioID != previousGuideID
        } else {
            enableFocusedAudio()
        }
        if viewingMode != mode { watchSession = ChannelWatchSession() }
        viewingMode = mode
        if mode == .tv {
            ensureTVSelection()
            if previousMode == .mosaic, let focusedID, let path = focusedPreviewPath {
                players[focusedID]?.moveLiveStream(key: path, to: timeshiftMode)
            }
        } else if leavingTV, let focusedID, let previousTVPath, previousTVPath == focusedPreviewPath,
                  mode == .mosaic || guidePreviewID == focusedID {
            if mode == .epg { guideTimeshiftTunerID = focusedID }
            else { players[focusedID]?.moveLiveStream(key: previousTVPath, to: nil) }
            setFocusedID(nil, keepingAudio: true)
        } else {
            setFocusedID(nil)
        }
        if let retainedAudio, audioID != retainedAudio { setAudio(retainedAudio) }
        updateFocusedAudio()
        updateProgramme()
        saveViewingState()
        requestReconciliation()
    }

    func setGuidePreview(_ id: String?) {
        guard guidePreviewID != id else { return }
        guideTimeshiftTunerID = nil
        guidePreviewID = id
        invalidateTunerPresentation()
        updateProgramme()
        requestReconciliation()
    }

    var canSelectFocusedTuner: Bool {
        guard !connection.isRemote, (viewingMode == .mosaic || viewingMode == .tv),
              let id = focusedID, tuners.contains(where: { $0.id == id }) else { return false }
        // A saved channel remains manual while the channel catalogue is unavailable.
        return savedManual[id] == nil && manual[id] == nil
    }

    func selectFocusedTuner(_ id: String) {
        guard canSelectFocusedTuner, tuners.contains(where: { $0.id == id }) else { return }
        lastTVTunerID = id
        focus(id)
        requestReconciliation()
    }

    func ensureTVSelection() {
        guard viewingMode == .tv else { return }
        let target = tuners.first { $0.id == lastTVTunerID } ?? tuners.first { $0.id == focusedID } ??
            tuners.first { preview(for: $0) != nil } ?? tuners.first
        // Keep the preferred tuner through an empty status response or a temporary
        // outage. A fallback must not replace the user's saved choice.
        if lastTVTunerID == nil, let target {
            lastTVTunerID = target.id
            saveViewingState()
        }
        guard focusedID != target?.id else { return }
        setFocusedID(target?.id)
        playbackRevision = UUID()
    }

    func followAll() {
        tunerAllocation = nil
        let changed = Set(savedManual.keys).union(manual.keys)
        manual.removeAll()
        savedManual.removeAll()
        saveSelections()
        for id in changed { players[id]?.stop() }
        updateFocusedAudio()
        updateProgramme()
        requestReconciliation()
    }

    var canOccupyAllTuners: Bool {
        connected && !paused && !tuners.isEmpty && choices.contains { $0.mapped && TunerAllocation.carrierKey(for: $0) != nil }
    }

    func occupyAllTuners() {
        guard canOccupyAllTuners else { return }
        let current = Dictionary(tuners.compactMap { tuner in currentChoice(for: tuner).map { (tuner.id, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        let plan = TunerAllocation.plan(tuners: tuners, choices: choices, current: current)
        guard !plan.assignments.isEmpty else { return }
        var selections = manual, saved = savedManual
        for (id, choice) in plan.assignments {
            if let tuner = tuners.first(where: { $0.id == id }), preview(for: tuner)?.path != choice.preview.path {
                players[id]?.stop()
            }
            selections[id] = choice
            saved[id] = choice.id
        }
        manual = selections; savedManual = saved
        saveSelections()
        tunerAllocation = plan
        setViewingMode(.mosaic)
        updateProgramme()
    }

    func dismissTunerAllocation() { tunerAllocation = nil }

    private func requestReconciliation() {
        playbackRevision = UUID()
        preloader.cancel()
        previousLoader.cancel()
        let allowed = Set(playbackTuners.map(\.id))
        for (id, player) in players where !allowed.contains(id) { player.setMuted(true); player.stop() }
        Task { await reconcile() }
    }

    func suspendPreviews(_ suspended: Bool) {
        guard previewsSuspended != suspended else { return }
        previewsSuspended = suspended
        invalidateTunerPresentation()
        requestReconciliation()
    }

    func preview(for tuner: Tuner) -> Preview? {
        if let choice = manual[tuner.id] { return choice.preview }
        if savedManual[tuner.id] != nil { return nil }
        let following = followingPreviews(for: tuner)
        return following.first { $0.id == selected[tuner.id] } ?? following.first
    }

    func followingPreviews(for tuner: Tuner) -> [Preview] {
        tunerPresentation.following[tuner.id] ?? tuner.previews
    }

    func currentChoice(for tuner: Tuner) -> StreamChoice? {
        StreamChoice.current(for: preview(for: tuner), input: tuner.input, choices: choices, channels: channels)
    }

    private var navigationCache: (group: String, catalog: Int, inputs: [String], rows: [TVChannelRow])?

    /// The main channel list and the next/previous buttons share one ordered catalog.
    var tvListRows: [TVChannelRow] {
        let inputs = tuners.map(\.id)
        if navigationCache?.group != tvGroup || navigationCache?.catalog != channelIconRevision ||
            navigationCache?.inputs != inputs {
            navigationCache = (tvGroup, channelIconRevision, inputs, tvChannelOrder.sorted(tvChannelRows(group: tvGroup)))
        }
        return navigationCache?.rows ?? []
    }

    private func adjacentTVChannel(_ direction: Int) -> Channel? {
        tvListRows.adjacentChannel(programmeChannel?.uuid, direction)
    }

    var canSwitchFocusedChannel: Bool {
        guard connected, !paused, let tuner = tuners.first(where: { $0.id == focusedID }) else { return false }
        if viewingMode == .tv { return adjacentTVChannel(1) != nil }
        return viewingMode != .recordings && choices.filter { $0.mapped && $0.matches(input: tuner.input) }.count > 1
    }

    func switchFocusedChannel(direction: Int) {
        if viewingMode == .tv {
            if let channel = adjacentTVChannel(direction) { playTVChannel(channel) }
            return
        }
        guard canSwitchFocusedChannel, let tuner = tuners.first(where: { $0.id == focusedID }),
              let choice = StreamChoice.adjacent(to: currentChoice(for: tuner)?.id, direction: direction,
                                                 input: tuner.input, choices: choices) else { return }
        choose(choice, for: tuner)
    }

    func setPreloadNextChannel(_ value: Bool) {
        guard value != preloadNextChannel else { return }
        preloadNextChannel = value
        preferences.set(value, forKey: ChannelPreloader.preferenceKey)
        updatePreload()
    }

    private func updatePreload() {
        let reserved = [preloader, previousLoader].filter { $0.player != nil }.count
        let busy = tuners.filter { ($0.input.subs ?? 0) > 0 }.count
        guard connection.isRemote || PlaybackMetrics.canPreload(busy: busy, total: tuners.count, reserved: reserved),
              preloadNextChannel, viewingMode == .tv, !previewsSuspended, connected, !paused, let api,
              let tuner = tuners.first(where: { $0.id == focusedID }),
              let current = preview(for: tuner), players[tuner.id]?.isWatching(path: current.path) == true,
              let next = adjacentTVChannel(1) else {
            preloader.cancel()
            previousLoader.cancel()
            return
        }
        func prepare(_ channel: Channel, _ loader: ChannelPreloader) {
            guard let (target, choice) = ChannelPlayback.target(channel: channel, tuners: tuners,
                                                                choices: choices, preferredID: focusedID),
                  choice.preview.path != current.path else { loader.cancel(); return }
            let key = ChannelPreloader.Key(tuner: target.id, path: choice.preview.path, mode: liveTimeshiftMode)
            loader.prepare(key, preferences: preferences) { [weak self, weak loader] player in
                guard let self, self.api === api, self.focusedPreviewPath == current.path else { return }
                try await self.prepareLivePlayer(player, api: api, preview: choice.preview, channel: channel,
                                                 mode: key.mode) {
                    loader?.player === player && self.focusedPreviewPath == current.path
                }
            }
        }
        prepare(next, preloader)
        // Wait for the first candidate to settle before reserving another input.
        if preloadPrevious, !connection.isRemote, tuners.count >= 3, preloader.ready,
           let previous = adjacentTVChannel(-1), previous.uuid != next.uuid,
           previousLoader.key != nil || tuners.contains(where: { idle in idle.input.subs == 0 &&
               choices.contains(where: { choice in choice.plays(previous) && choice.matches(input: idle.input) })
           }) {
            prepare(previous, previousLoader)
        } else { previousLoader.cancel() }
    }

    func setTimeshiftMode(_ mode: TimeshiftMode) {
        guard mode != timeshiftMode else { return }
        timeshiftMode = mode
        preferences.set(mode.rawValue, forKey: TimeshiftMode.preferenceKey)
        if let timeshiftTunerID {
            players[timeshiftTunerID]?.stop()
            requestReconciliation()
        } else if viewingMode == .mosaic {
            let bufferedPlayers = players.values.filter(\.hasTimeshiftSession)
            for player in bufferedPlayers { player.stop() }
            if !bufferedPlayers.isEmpty { requestReconciliation() }
        }
    }

    private var timeshiftTunerID: String? { viewingMode == .tv ? focusedID : guideTimeshiftTunerID }

    func startTimeshift(for playback: Playback) {
        guard let timeshiftTunerID, players[timeshiftTunerID] === playback, playback.canStartTimeshift else { return }
        playback.stop()
        requestReconciliation()
    }

    func setPollingSeconds(_ seconds: Int) {
        let value = PollingInterval.validated(seconds)
        guard value != pollingSeconds else { return }
        pollingSeconds = value
        preferences.set(value, forKey: PollingInterval.key)
        // Wake the interval wait so the new duration takes effect. Current
        // requests and VLC streams keep running.
        pollingSleep?.cancel()
    }

    private func takePrepared(_ id: String, path: String) -> Playback? {
        let key = ChannelPreloader.Key(tuner: id, path: path, mode: liveTimeshiftMode)
        defer { preloader.cancel(); previousLoader.cancel() }
        return preloader.take(key) ?? previousLoader.take(key)
    }

    func choose(_ choice: StreamChoice?, for tuner: Tuner, focusInTV: Bool = false) {
        tunerAllocation = nil
        manual[tuner.id] = choice
        savedManual[tuner.id] = choice?.id
        saveSelections()
        if focusInTV, focusedID != tuner.id { focus(tuner.id) }
        if focusedID == tuner.id { enableFocusedAudio() }
        updateFocusedAudio()
        updateProgramme()
        // Stop the previous channel immediately, even while its ticket request is pending.
        players[tuner.id]?.stop()
        if preloadNextChannel, viewingMode == .tv, focusedID == tuner.id, let choice,
           let prepared = takePrepared(tuner.id, path: choice.preview.path) {
            prepared.markSwitch()
            installPlayer(prepared, for: tuner.id)
            prepared.setMuted(audioID != tuner.id)
            prepared.confirmWatching()
        }
        requestReconciliation()
    }

    func loadSelections(for connection: Connection, forceMosaic: Bool = false) {
        selectionScope = SelectionStore.scope(for: connection)
        watchSession = ChannelWatchSession()
        let cutoff = Date().addingTimeInterval(-ChannelWatchVisit.lifetime)
        channelVisits = selectionScope.map { selectionStore.channelVisits(scope: $0).filter { $0.date > cutoff } } ?? []
        frequentChannels = ChannelWatchVisit.ranking(channelVisits)
        watchedChannels = selectionScope.map { selectionStore.watchedChannels(scope: $0) } ?? []
        savedManual = selectionScope.map { selectionStore.load(scope: $0) } ?? [:]
        manual = [:]
        let state = selectionScope.map { selectionStore.loadViewingState(scope: $0) } ?? ViewingState()
        tvChannelOrder = state.channelOrder ?? .recent
        if !pendingViewingInteraction {
            viewingMode = state.mode
            lastTVTunerID = state.tunerID
            focusedID = nil
        } else if lastTVTunerID == nil {
            lastTVTunerID = state.tunerID
        }
        if forceMosaic { viewingMode = .mosaic; focusedID = nil }
        if !supportedViewingModes.contains(viewingMode) { viewingMode = .tv }
        if !pendingAudioInteraction {
            preferredAudioID = state.audioTunerID
            suppressAutomaticAudio = true
            focusedAudioPath = nil
            setAudio(nil)
        }
        pendingViewingInteraction = false
        pendingAudioInteraction = false
        saveViewingState()
    }

    private func saveSelections() {
        if let selectionScope { selectionStore.save(savedManual, scope: selectionScope) }
    }

    private func saveViewingState() {
        guard let selectionScope else { pendingViewingInteraction = true; return }
        selectionStore.saveViewingState(ViewingState(mode: viewingMode, tunerID: lastTVTunerID, audioTunerID: preferredAudioID,
                                                     channelOrder: tvChannelOrder == .recent ? nil : tvChannelOrder),
                                        scope: selectionScope)
    }

    private func enableFocusedAudio() {
        if suppressAutomaticAudio { suppressAutomaticAudio = false; focusedAudioPath = nil }
    }

    func resolveSelections() {
        let ids = Set(tuners.map(\.id))
        let catalog = Dictionary(choices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        manual = savedManual.reduce(into: [:]) { result, item in
            if ids.contains(item.key), let choice = catalog[item.value] { result[item.key] = choice }
        }
    }

    func focus(_ id: String?) {
        guard (viewingMode != .recordings && viewingMode != .epg) || id == nil else { return }
        enableFocusedAudio()
        if let id { lastTVTunerID = id }
        setFocusedID(id, rememberingSilence: true)
        updateFocusedAudio()
        saveViewingState()
    }

    private func setFocusedID(_ id: String?, keepingAudio: Bool = false, rememberingSilence: Bool = false) {
        guard focusedID != id else { return }
        focusedID = id
        if !detachedTiles.isEmpty { requestReconciliation() }
        focusedAudioPath = focusedPreviewPath
        if !keepingAudio {
            let audio = focusedAudioPath == nil || suppressAutomaticAudio ? nil : id
            setAudio(audio, remember: audio != nil || rememberingSilence)
        }
        updateProgramme()
    }

    private var focusedPreviewPath: String? {
        guard connected, !paused, let tuner = tuners.first(where: { $0.id == focusedID }) else { return nil }
        return preview(for: tuner)?.path
    }

    func updateFocusedAudio() {
        let path = focusedPreviewPath
        if suppressAutomaticAudio || focusedID == nil {
            focusedAudioPath = path
            restorePreferredAudio()
            return
        }
        guard path != focusedAudioPath else { return }
        focusedAudioPath = path
        let audio = path == nil ? nil : focusedID
        setAudio(audio, remember: audio != nil)
    }

    private func restorePreferredAudio() {
        guard connected, !paused, let id = preferredAudioID,
              playbackTuners.contains(where: { $0.id == id && preview(for: $0) != nil }) else {
            setAudio(nil)
            return
        }
        setAudio(id)
    }

    private var programmeTunerID: String? { focusedID ?? guideTimeshiftTunerID }

    var programmeChannel: Channel? {
        guard let id = programmeTunerID, let tuner = tuners.first(where: { $0.id == id }), let preview = preview(for: tuner) else { return nil }
        return ProgrammeSchedule.channel(for: preview, channels: channels)
    }

    func channel(for tuner: Tuner) -> Channel? {
        preview(for: tuner).flatMap { ProgrammeSchedule.channel(for: $0, channels: channels) }
    }

    func channel(for subscription: Subscription, on input: Input) -> Channel? {
        subscription.usageChannel(on: input, services: services, channels: channels)
    }

    func tvChannelRows(group: String) -> [TVChannelRow] {
        let rows = TVChannelRow.rows(channels: channels, choices: choices,
                                     group: group.hasPrefix("local-") ? "" : group, tuners: tuners)
        return channelLibrary.sorted(rows, group: group)
    }

    var previousChannel: Channel? {
        guard viewingMode == .tv, connected, !paused,
              let id = watchedChannels.first(where: { $0 != programmeChannel?.uuid }),
              let channel = channels.first(where: { $0.uuid == id && $0.enabled != false }),
              ChannelPlayback.target(channel: channel, tuners: tuners, choices: choices, preferredID: focusedID) != nil else { return nil }
        return channel
    }

    func playPreviousChannel() {
        if let previousChannel { playTVChannel(previousChannel) }
    }

    func playChannel(number: Double) -> ChannelNumberMatch? {
        guard viewingMode == .tv, connected, !paused else { return nil }
        let match = ChannelNumberMatch.find(number, in: channels.filter { !channelLibrary.hidden.contains($0.uuid) }) { channel in
            ChannelPlayback.target(channel: channel, tuners: tuners, choices: choices, preferredID: focusedID) != nil
        }
        if case .channel(let channel) = match, programmeChannel?.uuid != channel.uuid {
            playTVChannel(channel)
        }
        return match
    }

    func playTVChannel(_ channel: Channel) {
        guard viewingMode == .tv, connected, !paused,
              let current = channels.first(where: { $0.uuid == channel.uuid && $0.enabled != false }),
              let (tuner, choice) = ChannelPlayback.target(channel: current, tuners: tuners,
                                                         choices: choices, preferredID: focusedID) else { return }
        choose(choice, for: tuner, focusInTV: true)
    }

    func recordingChannel(for recording: SavedRecording) -> Channel? {
        RecordingChannel.resolve(recording, channels: channels)
    }

    func channelIcon(for channel: Channel) async -> NSImage? {
        guard connected, let api, let url = api.channelIconURL(for: channel) else { return nil }
        if let cached = channelIcons.object(forKey: url as NSURL) { return cached }
        let token = generation
        do {
            guard let data = try await api.channelIconData(from: url), !Task.isCancelled,
                  token == generation, let image = NSImage(data: data), image.isValid,
                  image.size.width > 0, image.size.height > 0 else { return nil }
            channelIcons.setObject(image, forKey: url as NSURL, cost: data.count)
            return image
        } catch { return nil }
    }

    func updateProgramme(force: Bool = false) {
        guard connected, !paused, let api, let id = programmeTunerID,
              let tuner = tuners.first(where: { $0.id == id }), let preview = preview(for: tuner),
              let channel = programmeChannel else { clearProgramme(); return }
        let language = L10n.language
        let request = [id, preview.path, channel.uuid, language.rawValue].joined(separator: "\n")
        guard force || request != programmeRequest else { return }
        if programmeRequest == request { programmeTask?.cancel() } else { clearProgramme() }
        programmeRequest = request
        programmeLoading = true
        let token = generation
        programmeTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let schedule = try await api.programmeSchedule(channelID: channel.uuid, language: language)
                    guard let self, !Task.isCancelled, self.generation == token, self.programmeRequest == request else { return }
                    let oldest = self.player(for: id).timeshiftRange.map {
                        Date().timeIntervalSince1970 + $0.lowerBound - ProcessInfo.processInfo.systemUptime
                    } ?? Date().timeIntervalSince1970
                    let incoming = Set(schedule.events.map(\.id))
                    let previous = self.programme?.events.filter {
                        $0.stop >= oldest && $0.stop <= Date().timeIntervalSince1970 && !incoming.contains($0.id)
                    } ?? []
                    self.programme = ProgrammeSchedule(events: previous + schedule.events, channelID: channel.uuid)
                    self.programmeError = nil
                    self.programmeLoading = false
                } catch {
                    guard let self, !Task.isCancelled, self.generation == token, self.programmeRequest == request else { return }
                    self.programmeError = .context("programmeUnavailable", .wrapping(error))
                    self.programmeLoading = false
                }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    private func clearProgramme() {
        programmeTask?.cancel(); programmeTask = nil; programmeRequest = nil
        programme = nil; programmeError = nil; programmeLoading = false
    }

    func physicalMultiplex(for tuner: Tuner) -> Multiplex? {
        Snapshot.multiplex(for: tuner.input, multiplexes: multiplexes)
    }

    private var tunerPresentation: TunerPresentation {
        if let cachedTunerPresentation { return cachedTunerPresentation }
        guard connected, !paused else {
            let result = TunerPresentation(headers: [:], following: Dictionary(tuners.map { ($0.id, $0.previews) }, uniquingKeysWith: { first, _ in first }))
            cachedTunerPresentation = result
            return result
        }
        let inputs = tuners.map(\.input)
        var sources = [String: [String]]()
        var paths = [String: String]()
        // Saved choices that are stopped in TV mode must not prevent the
        // playing tile from showing its actual reception source.
        for tuner in visibleTuners {
            if let choice = manual[tuner.id] {
                sources[tuner.id] = Snapshot.sources(for: choice.service, inputs: inputs, subscriptions: subscriptions).map(\.id)
                paths[tuner.id] = choice.preview.path
            } else if savedManual[tuner.id] != nil {
                sources[tuner.id] = []
            }
        }
        let result = TunerHeaders.presentation(tuners: tuners, manualSources: sources, manualPaths: paths,
                                               activeIDs: Set(visibleTuners.map(\.id)))
        cachedTunerPresentation = result
        return result
    }

    private func invalidateTunerPresentation() {
        cachedTunerPresentation = nil
        cachedTunerUsage = nil
    }

    func headerTuner(for tuner: Tuner) -> Tuner {
        let id = tunerPresentation.headers[tuner.id] ?? tuner.id
        return tuners.first { $0.id == id } ?? tuner
    }

    func showsRoutingNote(for tuner: Tuner) -> Bool {
        guard manual[tuner.id] != nil else { return false }
        let inputs = sources(for: tuner)
        return !connected || paused || inputs.count != 1 || inputs.first?.id != headerTuner(for: tuner).id
    }

    func displayedMultiplex(for tuner: Tuner) -> Multiplex? {
        if let choice = manual[tuner.id] { return choice.multiplex }
        return physicalMultiplex(for: headerTuner(for: tuner))
    }

    func sources(for tuner: Tuner) -> [Input] {
        guard let choice = manual[tuner.id] else { return [headerTuner(for: tuner).input] }
        return Snapshot.sources(for: choice.service, inputs: tuners.map(\.input), subscriptions: subscriptions)
    }

    func player(for id: String) -> Playback {
        if let player = players[id] { return player }
        let player = Playback(preferences: preferences)
        installPlayer(player, for: id)
        return player
    }

    private func installPlayer(_ player: Playback, for id: String) {
        player.beganWatching = { [weak self] path in
            guard let self, self.viewingMode == .tv, self.focusedID == id, self.connected, !self.paused,
                  let scope = self.selectionScope, let tuner = self.tuners.first(where: { $0.id == id }),
                  self.preview(for: tuner)?.path == path, let channel = self.channel(for: tuner) else { return }
            self.updatePreload()
            guard self.watchedChannels.first != channel.uuid else { return }
            self.watchedChannels = self.selectionStore.recordWatched(channel.uuid, scope: scope)
        }
        players[id] = player
    }

    func start(initialConnection: Connection? = nil, externalConnection: Connection? = nil, forceMosaic: Bool = false,
               restoreProfile: ((Connection) -> ServerProfile?)? = nil,
               onInitial: ((Connection) -> Void)? = nil) {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            // Reading a file in Documents can wait for macOS file-access consent.
            // Let the window appear first and keep that wait off AppKit's thread.
            var initial = await Task.detached(priority: .userInitiated) { initialConnection ?? Connection.initial() }.value
            guard !Task.isCancelled, let self else { return }
            var fallback = externalConnection
            if let profile = restoreProfile?(initial) {
                initial.hlsQuality = profile.hlsQuality
                if let restored = profile.streamingProfile { initial.streamingProfile = restored }
                if let address = profile.externalAddress {
                    fallback = await Task.detached(priority: .userInitiated) { address.connection() }.value
                }
            }
            guard !Task.isCancelled else { return }
            self.preferredConnection = initial
            self.externalConnection = fallback
            self.connection = initial
            if initialConnection == nil && ProcessInfo.processInfo.arguments.contains("--import-connection-stdin") {
                do { try initial.save() }
                catch {
                    self.error = .wrapping(error); self.loading = false; self.polling = nil
                    return
                }
            }
            self.loadSelections(for: initial, forceMosaic: forceMosaic)
            if initialConnection == nil, let requested = self.preferences.string(forKey: "launchSection"),
               let section = ViewingMode(rawValue: requested), self.supportedViewingModes.contains(section) {
                self.viewingMode = section
            }
            self.connectAPI(initial)
            if fallback != nil { self.observeNetworkChanges() }
            onInitial?(initial)
            while !Task.isCancelled {
                if !self.paused { await self.refresh() }
                guard !Task.isCancelled else { return }
                let seconds = self.connection == self.externalConnection ?
                    min(self.pollingSeconds, Self.internalCheckInterval) : self.pollingSeconds
                let wait = Task<Void, Never> { try? await Task.sleep(for: .seconds(seconds)) }
                self.pollingSleep = wait
                await withTaskCancellationHandler(operation: { await wait.value }, onCancel: { wait.cancel() })
            }
        }
    }

    private func observeNetworkChanges() {
        let monitor = NWPathMonitor()
        networkMonitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] _ in
            Task { @MainActor in
                guard let self, let monitor, self.networkMonitor === monitor else { return }
                self.nextInternalCheck = .distantPast
                self.pollingSleep?.cancel()
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    func shutdown() {
        history.save(sync: true)
        tunerAllocation = nil
        saveSelections()
        saveViewingState()
        clearProgramme()
        generation = UUID()
        playbackToRestore = nil
        networkMonitor?.cancel()
        networkMonitor = nil
        internalCatalog = nil
        recorder.configure(nil)
        recordings.configure(nil)
        polling?.cancel()
        pollingSleep?.cancel()
        pollingSleep = nil
        polling = nil
        api?.close()
        api = nil
        stopPlayers()
        focusedID = nil
        guidePreviewID = nil
        guideTimeshiftTunerID = nil
    }

    func apply(_ connection: Connection, externalConnection: Connection? = nil, asCurrent: Bool = true) throws {
        guard connection.isValid else { throw AppError.message(connection.isRemote ? "remoteConnectionRequired" : "invalidAddressInput") }
        guard connection.acceptsExternal(externalConnection) else { throw AppError.message("invalidExternalAddress") }
        try externalConnection?.savePassword()
        if asCurrent { try connection.save() }
        else { try connection.savePassword() }
        shutdown()
        if SelectionStore.scope(for: configuredConnection) != SelectionStore.scope(for: connection) {
            guideSession = GuideSession()
        }
        preferredConnection = connection
        self.externalConnection = externalConnection
        self.connection = connection
        clearServerData()
        selectionScope = nil; pendingViewingInteraction = false; pendingAudioInteraction = false
        paused = false
        start(initialConnection: connection, externalConnection: externalConnection, forceMosaic: !asCurrent)
    }

    private func clearServerData() {
        services = []; channels = []; tuners = []; players = [:]
        multiplexes = []; choices = []; manual = [:]; savedManual = [:]; subscriptions = []; receptionWarning = nil
        channelIcons.removeAllObjects()
        channelIconRevision += 1
        catalogDate = .distantPast
        profileCatalog = nil
        error = nil; catalogWarning = nil; connected = false; loading = true; refreshing = false; lastUpdate = nil
    }

    private func connectAPI(_ endpoint: Connection, using preparedAPI: API? = nil) {
        let client = preparedAPI ?? makeAPI(endpoint)
        client.serverID = profileID
        api = client
        recorder.configure(endpoint.isRemote ? nil : client)
        recordings.configure(endpoint.isRemote ? nil : client)
        recordings.setActive(viewingMode == .recordings)
    }

    private func switchEndpoint(to endpoint: Connection, using preparedAPI: API? = nil) {
        let mode = viewingMode
        let currentTuner = (focusedID ?? guidePreviewID).flatMap { id in tuners.first { $0.id == id } }
        if let currentTuner, let channel = channel(for: currentTuner) {
            playbackToRestore = (channel.uuid, audioID == currentTuner.id)
        }
        saveSelections()
        saveViewingState()
        clearProgramme()
        stopPlayers()
        generation = UUID()
        api?.close()
        connection = endpoint
        clearServerData()
        focusedID = nil; guidePreviewID = nil; guideTimeshiftTunerID = nil
        loadSelections(for: endpoint)
        if supportedViewingModes.contains(mode) { viewingMode = mode }
        saveViewingState()
        connectAPI(endpoint, using: preparedAPI)
        nextInternalCheck = Date().addingTimeInterval(TimeInterval(Self.internalCheckInterval))
        if endpoint.isRemote { pollingSleep?.cancel() }
    }

    private func restoreChannelAfterSwitch(prepared: PreparedPlayback? = nil) {
        var adopted = false
        defer { if !adopted { prepared?.player.stop() } }
        guard let playback = playbackToRestore else { return }
        playbackToRestore = nil
        guard viewingMode == .tv || viewingMode == .epg,
              let channel = channels.first(where: { $0.uuid == playback.channelID }),
              let (tuner, choice) = ChannelPlayback.target(channel: channel, tuners: tuners,
                                                           choices: choices, preferredID: prepared?.tunerID ?? focusedID) else { return }
        if viewingMode == .epg { setGuidePreview(tuner.id) }
        choose(choice, for: tuner, focusInTV: viewingMode == .tv)
        if let prepared, prepared.tunerID == tuner.id, prepared.path == choice.preview.path {
            installPlayer(prepared.player, for: tuner.id)
            adopted = true
        }
        if playback.audible { setAudio(tuner.id, remember: true) }
        else if audioID == tuner.id { muteLiveAudio() }
        if adopted { prepared?.player.setMuted(audioID != tuner.id) }
    }

    func togglePause() {
        tunerAllocation = nil
        paused.toggle()
        if paused { stopPlayers() }
        else { Task { await refresh() } }
        updateProgramme()
    }

    func toggleAudio(_ id: String) {
        if audioID == id {
            muteLiveAudio()
        } else {
            suppressAutomaticAudio = false
            setAudio(id, remember: true)
        }
    }

    func muteLiveAudio() {
        guard audioID != nil || preferredAudioID != nil else { return }
        suppressAutomaticAudio = true
        setAudio(nil, remember: true)
    }

    func toggleMute() {
        if viewingMode == .recordings { recordings.toggleMute(); return }
        guard connected, !paused else { return }
        if let audioID { toggleAudio(audioID); return }
        let target = focusedID.flatMap { id in playbackTuners.first { $0.id == id } } ??
            (focusedID == nil ? playbackTuners.first { preview(for: $0) != nil } : nil)
        if let target, preview(for: target) != nil { toggleAudio(target.id) }
    }

    private func setAudio(_ id: String?, remember: Bool = false) {
        if remember {
            if selectionScope == nil { pendingAudioInteraction = true }
            if preferredAudioID != id {
                preferredAudioID = id
                if selectionScope != nil { saveViewingState() }
            }
        }
        guard audioID != id else { return }
        audioID = id
        for (key, player) in players { player.setMuted(key != audioID) }
    }

    func select(_ preview: Preview, for tuner: Tuner) {
        selected[tuner.id] = preview.id
        if focusedID == tuner.id { enableFocusedAudio() }
        updateFocusedAudio()
        updateProgramme()
        requestReconciliation()
    }

    private func stopPlayers() {
        preloader.cancel()
        previousLoader.cancel()
        watchSession = ChannelWatchSession()
        setAudio(nil)
        for player in players.values { player.stop() }
        focusedAudioPath = nil
    }

    func refresh(reloadCatalog: Bool = false) async {
        guard !refreshing, !paused, let api else { return }
        refreshing = true
        let token = generation
        defer { if token == generation { refreshing = false; loading = false } }
        if let externalConnection, connection == externalConnection, let preferredConnection,
           reloadCatalog || Date() >= nextInternalCheck {
            if await returnToInternal(preferredConnection, generation: token) { return }
            guard token == generation, !Task.isCancelled, !paused else { return }
        }
        do {
            if connection.isRemote {
                if reloadCatalog || Date().timeIntervalSince(catalogDate) > 60 || !connected {
                    async let upcomingProfiles: [StreamingProfile]? = playbackToRestore != nil ?
                        try? await api.streamingProfiles() : nil
                    let result: [Channel] = try await api.all("channel/grid")
                    let profiles = await upcomingProfiles
                    guard token == generation, !Task.isCancelled else { return }
                    if let profiles { profileCatalog = (api, profiles, Date().addingTimeInterval(60)) }
                    channels = result
                    choices = StreamChoice.remoteCatalog(result)
                    tuners = choices.isEmpty ? [] : [Tuner(input: .remotePlayback, previews: [], hasEPG: false, unresolvedTV: false)]
                    channelIcons.removeAllObjects()
                    channelIconRevision += 1
                    catalogDate = Date()
                    resolveSelections()
                }
                connected = true; error = nil; lastUpdate = Date()
                ensureTVSelection()
                restoreChannelAfterSwitch()
                updateProgramme()
                await reconcile()
                return
            }
            // Establish status connectivity before loading the larger catalog. A
            // temporary first-connection failure must not delay mapping for 30 s.
            let status = try await fetchInternalStatus(api)
            guard token == generation, !Task.isCancelled else { return }
            if reloadCatalog || Date().timeIntervalSince(catalogDate) > 600 {
                do {
                    let catalog = try await fetchInternalCatalog(api, previousMultiplexes: multiplexes)
                    guard token == generation, !Task.isCancelled else { return }
                    installInternalCatalog(catalog)
                } catch {
                    guard token == generation, !Task.isCancelled else { return }
                    catalogWarning = .context("catalogUnavailable", .wrapping(error, retrying: true))
                    // A status-only account can still inspect tuner state. Retry the catalog later.
                    catalogDate = Date().addingTimeInterval(-597)
                }
            }
            await finishInternalRefresh(status)
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            if !paused, let externalConnection, connection == preferredConnection, API.endpointUnreachable(error) {
                switchEndpoint(to: externalConnection)
                await refresh()
                return
            }
            self.error = .wrapping(error, retrying: true)
            connected = false
            stopPlayers()
            clearProgramme()
        }
    }

    private func fetchInternalStatus(_ client: API) async throws -> InternalStatus {
        let timeout = externalConnection == nil ? nil : Self.internalCheckTimeout
        async let inputs: GridResponse<Input> = client.read("status/inputs", timeout: timeout)
        async let subscriptions: GridResponse<Subscription> = client.read("status/subscriptions", timeout: timeout)
        return try await InternalStatus(inputs: inputs.entries, subscriptions: subscriptions.entries)
    }

    private func fetchInternalCatalog(_ client: API, previousMultiplexes: [Multiplex]) async throws -> InternalCatalog {
        async let serviceItems: [Service] = client.all("mpegts/service/grid")
        async let channelItems: [Channel] = client.all("channel/grid")
        async let multiplexItems: [Multiplex] = client.all("mpegts/mux/grid")
        let (services, channels) = try await (serviceItems, channelItems)
        do {
            return try await InternalCatalog(channels: channels, services: services, multiplexes: multiplexItems,
                                             warning: nil, fetchedAt: Date())
        } catch {
            try Task.checkCancellation()
            return InternalCatalog(channels: channels, services: services, multiplexes: previousMultiplexes,
                                   warning: .context("receptionUnavailable", .wrapping(error)), fetchedAt: Date())
        }
    }

    private func installInternalCatalog(_ catalog: InternalCatalog) {
        internalCatalog = catalog
        services = catalog.services; channels = catalog.channels; multiplexes = catalog.multiplexes
        receptionWarning = catalog.warning; catalogWarning = nil
        channelIcons.removeAllObjects()
        channelIconRevision += 1
        choices = StreamChoice.catalog(services: services, channels: channels, multiplexes: multiplexes)
        catalogDate = catalog.fetchedAt
    }

    private func finishInternalRefresh(_ status: InternalStatus, prepared: PreparedPlayback? = nil) async {
        history.sample(status.inputs, multiplexes: multiplexes, subscriptions: status.subscriptions, api: api)
        tuners = Snapshot.tuners(inputs: status.inputs, subscriptions: status.subscriptions, services: services, channels: channels)
        subscriptions = status.subscriptions
        resolveSelections()
        if viewingMode == .tv { ensureTVSelection() }
        else if let focusedID, !tuners.contains(where: { $0.id == focusedID }) { setFocusedID(nil) }
        connected = true; error = nil; lastUpdate = Date()
        restoreChannelAfterSwitch(prepared: prepared)
        updateProgramme()
        await reconcile()
    }

    private func returnToInternal(_ endpoint: Connection, generation token: UUID) async -> Bool {
        nextInternalCheck = Date().addingTimeInterval(TimeInterval(Self.internalCheckInterval))
        let candidate = makeAPI(endpoint)
        defer { if api !== candidate { candidate.close() } }
        let status: InternalStatus
        do {
            status = try await fetchInternalStatus(candidate)
        } catch {
            guard token == generation, !paused, !Task.isCancelled, !API.endpointUnreachable(error) else { return false }
            switchEndpoint(to: endpoint, using: candidate)
            await refresh()
            return true
        }

        let catalog: InternalCatalog?
        if let cached = internalCatalog, Date().timeIntervalSince(cached.fetchedAt) < 600 {
            catalog = cached
        } else {
            catalog = try? await fetchInternalCatalog(candidate, previousMultiplexes: internalCatalog?.multiplexes ?? [])
        }
        guard token == generation, !paused, !Task.isCancelled else { return false }
        let prepared = await prepareInternalPlayback(using: candidate, status: status, catalog: catalog)
        guard token == generation, !paused, !Task.isCancelled else {
            prepared?.player.stop()
            return false
        }
        switchEndpoint(to: endpoint, using: candidate)
        if let catalog {
            installInternalCatalog(catalog)
            loading = false
            await finishInternalRefresh(status, prepared: prepared)
        } else {
            await refresh()
        }
        return true
    }

    private func prepareInternalPlayback(using client: API, status: InternalStatus,
                                         catalog: InternalCatalog?) async -> PreparedPlayback? {
        guard let catalog, let oldID = focusedID ?? guidePreviewID,
              let oldTuner = tuners.first(where: { $0.id == oldID }),
              let channel = channel(for: oldTuner), players[oldID]?.isPlaying == true else { return nil }
        let targetTuners = Snapshot.tuners(inputs: status.inputs, subscriptions: status.subscriptions,
                                          services: catalog.services, channels: catalog.channels)
        let targetChoices = StreamChoice.catalog(services: catalog.services, channels: catalog.channels,
                                                 multiplexes: catalog.multiplexes)
        guard let (tuner, choice) = ChannelPlayback.target(channel: channel, tuners: targetTuners,
                                                           choices: targetChoices, preferredID: lastTVTunerID) else { return nil }
        let revision = playbackRevision
        let token = generation
        let mode = viewingMode == .tv ? timeshiftMode : nil
        let preview = choice.preview
        do {
            let profile: StreamingProfile?
            if let id = client.connection.streamingProfile {
                profile = try await client.streamingProfiles().first { $0.id == id }
                guard profile != nil else { return nil }
            } else {
                profile = nil
            }
            let source = htspSource(api: client, profile: profile, timeshift: mode, preview: preview,
                                    channel: channel, channels: catalog.channels)
            let url: URL
            if source != nil {
                url = try client.streamURL(for: preview)
            } else {
                guard profile?.http != false else { return nil }
                url = try await client.ticketURL(for: preview)
            }
            guard generation == token, playbackRevision == revision, !paused, !Task.isCancelled else { return nil }
            let player = Playback(preferences: preferences)
            let subtitles = SubtitleSource.channel(server: selectionScope, id: channel.uuid)
            if let source {
                player.start(url: url, key: preview.path, tvTimeshift: mode, server: source, subtitlesFor: subtitles,
                             ticket: { try await client.ticketURL(for: preview) })
            } else {
                player.start(url: url, key: preview.path, tvTimeshift: mode, subtitlesFor: subtitles)
            }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(2))
            while generation == token, playbackRevision == revision, !paused, !Task.isCancelled {
                player.updateStatus()
                if player.failed || player.ended { break }
                if player.isPlaying || clock.now >= deadline {
                    return PreparedPlayback(tunerID: tuner.id, path: preview.path, player: player)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            player.stop()
        } catch { /* The regular playback path takes over if preloading fails. */ }
        return nil
    }

    private func htspSource(api: API, profile: StreamingProfile?, timeshift: TimeshiftMode?, preview: Preview,
                            channel: Channel?, channels: [Channel]) -> HTSPChannel? {
        let preferHTSP = timeshift?.prefersHTSP(profile: profile) ?? (profile?.htsp == true)
        guard !api.connection.isRemote, preferHTSP, let channel,
              channels.filter({ $0.name == channel.name && $0.enabled != false }).count == 1,
              !preview.path.hasPrefix("stream/service/") || channel.services?.count == 1,
              let endpoint = try? recordings.commercialPreferences.endpoint(for: api.connection) else { return nil }
        return HTSPChannel(name: channel.name, endpoint: endpoint, connection: api.connection,
                           httpFallback: profile?.http ?? true)
    }

    private func selectedProfile(api: API) async throws -> StreamingProfile? {
        let id = api.connection.streamingProfile
        guard id != nil || api.connection.isRemote else { return nil }
        if profileCatalog?.api !== api || (profileCatalog?.expires ?? .distantPast) <= Date() {
            let profiles = try await api.streamingProfiles()
            try Task.checkCancellation()
            guard self.api === api else { throw CancellationError() }
            profileCatalog = (api, profiles, Date().addingTimeInterval(60))
        }
        let profiles = profileCatalog?.profiles ?? []
        if api.connection.isRemote {
            guard let profile = StreamingProfile.remoteSelection(id: id, from: profiles) else {
                throw AppError.message("remoteProfileRequired")
            }
            return profile
        }
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw AppError.message("streamProfileMissing")
        }
        return profile
    }

    var liveTimeshiftMode: TimeshiftMode {
        connection.isRemote ? (timeshiftMode.allowsClient ? .client : .off) : timeshiftMode
    }

    func tuningFailure(for preview: Preview) -> TuningFailure? {
        guard !connection.isRemote, preview.path.hasPrefix("stream/service/"),
              let service = services.first(where: { $0.uuid == preview.path.dropFirst("stream/service/".count) }) else { return nil }
        return TuningFailure.reported(for: service, in: subscriptions)
    }

    // Both kinds of window use the same profile, transport and fallback rules.
    // The owner validates its selection again after each network request.
    func prepareLivePlayer(_ player: Playback, api: API, preview: Preview, channel: Channel?,
                           mode: TimeshiftMode?, isCurrent: () -> Bool) async throws {
        let profile = try await selectedProfile(api: api)
        guard !Task.isCancelled, self.api === api, isCurrent() else { return }
        let subtitles = SubtitleSource.channel(server: selectionScope, id: channel?.uuid ?? preview.path)
        if let source = htspSource(api: api, profile: profile, timeshift: mode, preview: preview,
                                   channel: channel, channels: channels) {
            player.start(url: try api.streamURL(for: preview), key: preview.path, tvTimeshift: mode,
                         server: source, subtitlesFor: subtitles, ticket: { try await api.ticketURL(for: preview) })
            return
        }
        guard profile?.http != false else { throw AppError.message("streamProfileRequiresChannel") }
        guard player.needsStart(key: preview.path, mode: mode) else { return }
        let url = try await api.ticketURL(for: preview, selectedProfile: profile?.id, preferAdaptive: true)
        guard !Task.isCancelled, self.api === api, isCurrent() else { return }
        player.start(url: url, key: preview.path, tvTimeshift: mode, subtitlesFor: subtitles)
    }

    private func sampleChannelVisit() {
        guard let scope = selectionScope else { return }
        let tuner = viewingMode == .tv && !previewsSuspended ? tuners.first { $0.id == focusedID } : nil
        let channel = tuner.flatMap { self.channel(for: $0) }
        let playing = tuner.flatMap { tuner -> Bool? in
            guard let preview = preview(for: tuner), let player = players[tuner.id] else { return nil }
            return player.isWatching(path: preview.path)
        } ?? false
        let now = Date()
        let counted = watchSession.sample(channel: channel?.uuid, playing: playing, uptime: ProcessInfo.processInfo.systemUptime)
        let cutoff = now.addingTimeInterval(-ChannelWatchVisit.lifetime)
        guard counted || channelVisits.first.map({ $0.date <= cutoff }) == true else { return }
        channelVisits.removeAll { $0.date <= cutoff }
        if counted, let channel { channelVisits.append(.init(channel: channel.uuid, date: now)) }
        selectionStore.saveChannelVisits(channelVisits, scope: scope)
        frequentChannels = ChannelWatchVisit.ranking(channelVisits)
    }

    private func reconcile() async {
        guard connected, !paused, let api else { stopPlayers(); return }
        let token = generation
        let revision = playbackRevision
        updateFocusedAudio()
        defer { sampleChannelVisit() }
        let targets = playbackTuners
        let wanted = Set(targets.filter { preview(for: $0) != nil }.map(\.id))
        for (id, player) in players where !wanted.contains(id) { player.setMuted(true); player.stop() }
        for tuner in targets {
            guard token == generation, revision == playbackRevision, !paused, connected, !Task.isCancelled else { return }
            guard let preview = preview(for: tuner) else { continue }
            let player = player(for: tuner.id)
            let tvMode = timeshiftTunerID == tuner.id ? liveTimeshiftMode : nil
            if player.isPlayingLiveStream(key: preview.path, mode: tvMode) {
                player.setMuted(audioID != tuner.id)
                player.updateStatus()
                continue
            }
            do {
                try await prepareLivePlayer(player, api: api, preview: preview, channel: channel(for: tuner), mode: tvMode) {
                    token == self.generation && revision == self.playbackRevision && !self.paused && self.connected &&
                        self.tuners.first(where: { $0.id == tuner.id }).flatMap { self.preview(for: $0) }?.path == preview.path
                }
                guard token == generation, revision == playbackRevision, !Task.isCancelled else { return }
                player.setMuted(audioID != tuner.id)
                player.updateStatus(reportedFailure: tuningFailure(for: preview))
            } catch {
                guard token == generation, revision == playbackRevision, !Task.isCancelled else { return }
                player.stop()
                self.error = .wrapping(error)
            }
        }
        for (id, player) in players where !wanted.contains(id) { player.stop() }
        if let audioID, !wanted.contains(audioID) { self.audioID = nil }
        let existing = Set(tuners.map(\.id))
        for id in Array(players.keys) where !existing.contains(id) { players.removeValue(forKey: id) }
        updatePreload()
    }
}
