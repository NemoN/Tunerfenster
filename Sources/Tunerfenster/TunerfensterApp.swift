import SwiftUI
import AppKit
import Darwin

@MainActor
private final class GridResizeState: ObservableObject {
    @Published private(set) var size = CGSize(width: 1280, height: 700)
    private var pending: Task<Void, Never>?

    func update(_ value: CGSize, immediately: Bool = false) {
        pending?.cancel()
        if immediately { size = value; return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self, self.size != value else { return }
            self.size = value
        }
    }
    deinit { pending?.cancel() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    lazy var fleet = ServerFleet()
    lazy var updater = UpdateChecker()
    lazy var playbackWindow = PlaybackWindow()
    var tvMenu: TVMenuController?
    private var terminating = false
    func applicationWillFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension == "app" { ProgrammeReminders.shared.install() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        let libraries = fleet.nodes.map { $0.monitor.recordings }.filter { $0.needsTerminationSync }
        guard !libraries.isEmpty else { return .terminateNow }
        terminating = true
        Task {
            await withTaskGroup(of: Void.self) { group in
                for library in libraries {
                    group.addTask { await library.prepareForTermination() }
                }
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { fleet.shutdown() }
    private var inactiveSince: Date?
    func applicationDidResignActive(_ notification: Notification) {
        if inactiveSince == nil { inactiveSince = Date() }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        let now = Date()
        if GuideSession.shouldRefresh(since: inactiveSince, now: now) {
            for node in fleet.nodes {
                node.monitor.guideSession.returnToNow(now)
                node.monitor.guideRefreshID = UUID()
            }
            fleet.refreshAll()
        }
        inactiveSince = nil
        LanguageStore.shared.localizeNativeMenus()
        Task { await updater.check(automatically: true) }
    }
}

@main
struct TunerfensterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var fleet: ServerFleet { delegate.fleet }
    private var updater: UpdateChecker { delegate.updater }
    private var playbackWindow: PlaybackWindow { delegate.playbackWindow }
    @ObservedObject private var language = LanguageStore.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var requestedSettingsPage: SettingsPage?
    @State private var recordingSection: RecordingWorkspaceSection = .recordings
    @State private var recordingServerFilter: RecordingServerFilter = .all

    init() {
        // Release verification runs the exact signed executable under its hardened
        // runtime, without opening streams or reading the TVHeadend password.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--check-remote-hls") {
            guard arguments.indices.contains(index + 1) else { exit(EXIT_FAILURE) }
            Task { @MainActor in
                do {
                    let remote = try Connection.fromImportData(FileHandle.standardInput.readDataToEndOfFile())
                    try await PlaybackCheck.runAdaptive(channel: arguments[index + 1], connection: remote)
                    exit(EXIT_SUCCESS)
                } catch {
                    fputs("HLS playback check failed.\n", stderr)
                    exit(EXIT_FAILURE)
                }
            }
            RunLoop.main.run()
            exit(EXIT_FAILURE)
        }
        if arguments.contains("--check-updater") {
            do {
                try UpdateInstaller.checkConfiguration()
                print("Bundled Sparkle updater configuration is valid.")
                exit(EXIT_SUCCESS)
            } catch {
                fputs("Updater configuration failed: \(error.localizedDescription)\n", stderr)
                exit(EXIT_FAILURE)
            }
        }
        if arguments.contains("--check-vlc") || arguments.contains("--check-playback") {
            switch VLC.shared {
            case .success(let api):
                print("Bundled VLC \(api.version) loaded from \(api.libraryURL.path).")
                if let index = arguments.firstIndex(of: "--check-playback") {
                    guard index + 1 < arguments.count else {
                        fputs("Usage: --check-playback /path/to/test.ts\n", stderr)
                        exit(EXIT_FAILURE)
                    }
                    do { try PlaybackCheck.run(api: api, file: URL(fileURLWithPath: arguments[index + 1])) }
                    catch { fputs("Playback check failed: \(error.localizedDescription)\n", stderr); exit(EXIT_FAILURE) }
                }
                exit(EXIT_SUCCESS)
            case .failure(let error):
                fputs("VLC playback engine could not load: \(error.localizedDescription)\n", stderr)
                exit(EXIT_FAILURE)
            }
        }
    }

    private func showSettings(_ page: SettingsPage) {
        requestedSettingsPage = page
        openSettings()
    }

    @State private var desktopSearch = ""
    @State private var searchKind: GlobalSearchHit.Kind?

    private func showSearch() {
        desktopSearch = ""
        searchKind = nil
        openWindow(id: GlobalSearchView.windowID)
    }

    @MainActor private func routeDesktop(_ action: DesktopRequests.Request.Action) async {
        func search(_ term: String) {
            desktopSearch = term
            searchKind = nil
            openWindow(id: GlobalSearchView.windowID)
        }
        for _ in 0..<40 {
            guard !Task.isCancelled else { return }
            if fleet.ready {
                switch action {
                case .guide:
                    fleet.setMode(.epg)
                    showMainWindow()
                    return
                case .search(let term):
                    search(term)
                    return
                case .tune(let channel):
                    if fleet.active.connected {
                        let query = channel.trimmingCharacters(in: .whitespacesAndNewlines)
                        let number = Double(query.replacingOccurrences(of: ",", with: "."))
                        let matches = fleet.active.tvChannelRows(group: "").filter {
                            $0.channel.name.localizedCaseInsensitiveCompare(query) == .orderedSame ||
                                (number != nil && $0.channel.number == number)
                        }
                        if matches.count == 1 { _ = watchChannel(matches[0].id, on: fleet.activeID, inMiniPlayer: false) }
                        else { search(query) }
                        return
                    }
                case .item(let value):
                    guard let target = DesktopTarget(identifier: value) else { return }
                    switch target {
                    case .channel(let server, let id):
                        if watchChannel(id, on: server, inMiniPlayer: false) { return }
                    case .recording(let server, let id):
                        if let source = fleet.recordingSources.first(where: { $0.id == server }), let api = source.api {
                            if let item = try? await api.savedRecordings().first(where: { $0.id == id }),
                               !Task.isCancelled, playGuideRecording(item, on: api) { return }
                            if !Task.isCancelled { fleet.active.error = .message("recordingNoticeMissing") }
                            return
                        }
                    case .programme(let server, let id):
                        if let source = fleet.recordingSources.first(where: { $0.id == server }), let api = source.api {
                            if let event = try? await api.guideEvent(id: id, language: L10n.language), !Task.isCancelled {
                                if event.isCurrent(at: Date()), watchChannel(event.channelUuid, on: server, inMiniPlayer: false) { return }
                                search(event.title ?? "")
                            }
                            return
                        }
                    }
                }
            }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
        fleet.active.error = .message("reminderChannelUnavailable")
    }

    private func playSearchHit(_ hit: GlobalSearchHit, inMiniPlayer: Bool) -> Bool {
        if let channel = hit.liveChannelID(at: Date()), let source = hit.source {
            return watchChannel(channel, on: source.id, inMiniPlayer: inMiniPlayer)
        }
        guard !inMiniPlayer, case .recording(let recording) = hit.value,
              playRecording(recording, source: hit.source, offline: hit.isOfflineCopy) else { return false }
        showMainWindow()
        return true
    }

    private func watchChannel(_ channel: String, on server: String, inMiniPlayer: Bool) -> Bool {
        guard !inMiniPlayer || playbackWindow.canOpenMenuMiniPlayer else { return false }
        let current = fleet.active
        let reuseLiveStream = inMiniPlayer && server == fleet.activeID && current.connected && !current.paused &&
            current.viewingMode == .tv && current.programmeChannel?.uuid == channel &&
            current.focusedID.map {
                let player = current.player(for: $0)
                return player.isPlaying || player.timeshiftPausedAt != nil
            } == true
        guard reuseLiveStream || fleet.watchChannel(channel, on: server) else { return false }
        if inMiniPlayer { return playbackWindow.openMenuMiniPlayer(on: fleet.active) }
        playbackWindow.closeMenuMiniPlayer()
        NSApp.activate()
        showMainWindow()
        return true
    }

    private func showMainWindow() {
        openWindow(id: "main")
        let window = NSApp.windows.first { $0.identifier?.rawValue == "main" }
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func playGuideRecording(_ recording: SavedRecording, on api: API) -> Bool {
        guard let source = fleet.recordingSources.first(where: { $0.api === api }),
              playRecording(recording, source: source, offline: recording.offlineRecordingID != nil, fromBeginning: recording.isRunning) else { return false }
        showMainWindow()
        return true
    }

    private func playRecording(_ recording: SavedRecording, source: RecordingServerSource?, offline: Bool,
                               fromBeginning: Bool = false) -> Bool {
        let sources = fleet.recordingSources
        let fallback = fleet.active.supportedViewingModes.contains(.recordings) ? fleet.activeID :
            fleet.nodes.first { $0.monitor.supportedViewingModes.contains(.recordings) }?.id
        guard let id = source?.id ?? fallback else { return false }
        guard let current = sources.first(where: { $0.id == id }),
              let node = fleet.nodes.first(where: { $0.id == id }),
              node.monitor.supportedViewingModes.contains(.recordings),
              source == nil || source?.localScope == current.localScope else { return false }
        let downloads = OfflineRecordings.shared
        let local = downloads.localRecordings(scope: current.localScope) +
            downloads.unmatchedRecordings(knownScopes: Set(sources.compactMap(\.localScope)))
        let hasLocal = local.contains { item, url in item.id == recording.id && url != nil }
        let canStream = !offline && recording.canPlay && current.api != nil && current.api === source?.api
        guard canStream || hasLocal else { return false }
        fleet.activate(id)
        guard fleet.activeID == id else { return false }
        recordingSection = .recordings
        recordingServerFilter = .all
        fleet.setMode(.recordings)
        let library = node.monitor.recordings
        library.setLocalRecordings(local, scope: current.localScope)
        Task { await library.play(recording, fromBeginning: fromBeginning, local: !canStream) }
        return true
    }

    var body: some Scene {
        Window("Tunerfenster \(AppInfo.version)", id: "main") {
            MainWorkspace(fleet: fleet, updater: updater, playbackWindow: playbackWindow,
                          showSettings: showSettings, showSearch: showSearch,
                          recordingSection: $recordingSection, recordingServerFilter: $recordingServerFilter)
                .modifier(DesktopIntegrationTasks(fleet: fleet, route: routeDesktop))
                .environment(\.playGuideRecording, playGuideRecording)
                .environment(\.locale, language.language.locale)
                .modifier(WindowAppearance())
                .onAppear {
                    fleet.tvWindows.mainPlayer = playbackWindow
                    fleet.start()
                    if delegate.tvMenu == nil {
                        delegate.tvMenu = TVMenuController(fleet: fleet, watch: watchChannel)
                    }
                    RecordingNotifications.shared.showMainWindow = {
                        showMainWindow()
                        NSApp.activate()
                    }
                    RecordingNotifications.shared.start(fleet: fleet)
                }
                .onChange(of: language.language) { _, _ in
                    delegate.tvMenu?.localize()
                    playbackWindow.channelDrawer.localize()
                    for session in fleet.tvWindows.sessions where session.selection == nil {
                        session.window?.title = fleet.tvWindows.title(for: session)
                    }
                    if Bundle.main.bundleURL.pathExtension == "app" { ProgrammeReminders.shared.install() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1320, height: 820)
        .windowResizability(.contentMinSize)
        .commands { TunerfensterCommands(fleet: fleet, updater: updater, playbackWindow: playbackWindow, showSearch: showSearch) }
        .environment(\.locale, language.language.locale)
        Window(L10n.text("receptionHistory"), id: "receptionHistory") {
            ReceptionHistoryView(fleet: fleet)
                .environment(\.locale, language.language.locale)
                .modifier(WindowAppearance())
        }.defaultSize(width: 840, height: 670)
        Window(L10n.text("softwareUpdates"), id: "updates") {
            UpdateView(updater: updater)
                .environment(\.locale, language.language.locale)
                .modifier(WindowAppearance())
        }
        .windowResizability(.contentSize)
        Window(L10n.text("globalSearchTitle"), id: GlobalSearchView.windowID) {
            GlobalSearchView(fleet: fleet, kind: $searchKind, play: playSearchHit, desktopSearch: desktopSearch)
                .environment(\.playGuideRecording, playGuideRecording)
                .environment(\.locale, language.language.locale)
                .modifier(WindowAppearance())
        }
        .defaultPosition(.center)
        .defaultSize(width: 570, height: 440)
        .windowResizability(.contentMinSize)
        Settings {
            ConnectionView(fleet: fleet, updater: updater, requestedPage: $requestedSettingsPage)
                .environment(\.locale, language.language.locale)
                .modifier(WindowAppearance())
        }
        .windowResizability(.contentSize)
        .environment(\.locale, language.language.locale)
        Window(L10n.text("menuAbout"), id: "about") {
            AboutView()
                .environment(\.locale, language.language.locale)
                .modifier(WindowAppearance())
        }
        .windowResizability(.contentSize)
    }
}

struct WindowAppearance: ViewModifier {
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("appAccent") private var accent = AppAccent.blue
    @AppStorage("interfaceTextSize") private var fontSize = 13.0
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system

    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance.colorScheme)
            .environment(\.workspaceAccent, accent)
            .environment(\.workspaceScheme, appearance.colorScheme ?? systemScheme)
            .tint(Color(nsColor: accent.native))
            .font(.system(size: fontSize))
            .onChange(of: appearance, initial: true) { _, value in value.apply() }
    }
}

private struct MainWorkspace: View {
    @ObservedObject var fleet: ServerFleet
    let updater: UpdateChecker
    let playbackWindow: PlaybackWindow
    let showSettings: (SettingsPage) -> Void
    let showSearch: () -> Void
    @Binding var recordingSection: RecordingWorkspaceSection
    @Binding var recordingServerFilter: RecordingServerFilter
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var reminders = ProgrammeReminders.shared
    @ObservedObject private var recordingNotices = RecordingNotifications.shared
    @State private var noticeOpenError: AppError?
    private var monitor: Monitor { fleet.active }

    private func openRecordingNotice(_ request: RecordingNotifications.OpenRequest) async {
        defer { if recordingNotices.openRequest == request { recordingNotices.openRequest = nil } }
        noticeOpenError = nil
        do {
            // A notification can launch the app before the saved servers are connected.
            for _ in 0..<40 {
                try Task.checkCancellation()
                if try await request.target.reveal(in: fleet) {
                    recordingServerFilter = .server(request.target.serverID)
                    recordingNotices.planningSelection = request.target.planning == true ? request.target : nil
                    recordingSection = request.target.planning == true ? .planned : .recordings
                    return
                }
                try await Task.sleep(for: .milliseconds(500))
            }
            throw AppError.message("recordingNoticeServerUnavailable")
        } catch {
            if !Task.isCancelled { noticeOpenError = .wrapping(error) }
        }
    }

    var body: some View {
        MonitorView(monitor: monitor, recordings: monitor.recordings, fleet: fleet, updater: updater, playbackWindow: playbackWindow, showSettings: showSettings,
                    showSearch: showSearch, recordingSection: $recordingSection, recordingServerFilter: $recordingServerFilter)
            .modifier(WorkspaceScale(mode: monitor.viewingMode))
            .onChange(of: fleet.ready, initial: true) { _, ready in
                if ready && UserDefaults.standard.string(forKey: "serverAddress") == nil &&
                    !UserDefaults.standard.bool(forKey: "offeredSetup") && fleet.active.connection.username.isEmpty {
                    showSettings(.server)
                }
            }
            .task(id: recordingNotices.openRequest) {
                if let request = recordingNotices.openRequest { await openRecordingNotice(request) }
            }
            .alert(L10n.text("recordingNoticeCannotOpen"), isPresented: Binding(
                get: { noticeOpenError != nil }, set: { if !$0 { noticeOpenError = nil } }
            )) { Button(L10n.text("close")) { noticeOpenError = nil } } message: {
                Text(noticeOpenError?.localizedDescription ?? "")
            }
            .task(id: reminders.watchRequest) {
                guard let reminder = reminders.watchRequest else { return }
                defer { if reminders.watchRequest == reminder { reminders.watchRequest = nil } }
                for _ in 0..<120 {
                    if fleet.watch(reminder) {
                        openWindow(id: "main")
                        NSApp.activate()
                        let window = NSApp.windows.first { $0.identifier?.rawValue == "main" }
                        window?.deminiaturize(nil)
                        window?.makeKeyAndOrderFront(nil)
                        return
                    }
                    if fleet.ready && !fleet.nodes.contains(where: { $0.id == reminder.serverID }) { break }
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                }
                monitor.error = .message("reminderChannelUnavailable")
            }
            .task {
                while !Task.isCancelled {
                    for node in fleet.nodes where node.monitor.connected {
                        if let api = node.monitor.programmeAPI { await reminders.refresh(serverID: node.id, api: api) }
                    }
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
            .task { await updater.runAutomaticChecks() }
    }
}

private struct MonitorView: View {
    @AppStorage("customShortcuts") private var shortcuts = Data()
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    @ObservedObject var recordings: RecordingLibrary
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var updater: UpdateChecker
    @ObservedObject var playbackWindow: PlaybackWindow
    let showSettings: (SettingsPage) -> Void
    let showSearch: () -> Void
    @Binding var recordingSection: RecordingWorkspaceSection
    @Binding var recordingServerFilter: RecordingServerFilter
    @AppStorage("onlyBusy") private var onlyBusy = false
    @AppStorage(ChannelKeys.reversedKey) private var reverseChannelKeys = false
    @AppStorage("preferredColumns") private var columns = 0
    @AppStorage("showGuideLiveVideo") private var showGuideLiveVideo = true
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var tvDrawerLogosOnly = false
    private var focusedID: String? { monitor.focusedID }
    private var focusedLivePlayback: Playback? {
        if let tile = fleet.guideTile { return tile.server.monitor.player(for: tile.tuner.id) }
        guard monitor.viewingMode == .tv || monitor.viewingMode == .mosaic,
              let focusedID, monitor.tuners.contains(where: { $0.id == focusedID }) else { return nil }
        return monitor.player(for: focusedID)
    }
    private var liveContext: PlaybackWindow.LiveContext {
        .init(playback: focusedLivePlayback, mode: monitor.viewingMode)
    }
    private var inlineGuideTile: ServerFleet.Tile? {
        guard showGuideLiveVideo, let tile = fleet.guideTile,
              tile.server.monitor.player(for: tile.tuner.id) !== playbackWindow.miniPlayer?.playback else { return nil }
        return tile
    }
    @StateObject private var gridResize = GridResizeState()
    @State private var choosingTVChannel = false
    @State private var mosaicSearch = ""
    @State private var toolbarWidth: CGFloat = 700
    private var toolbarExpansion: CGFloat { layoutProgress(toolbarWidth, from: 730, to: 980) }
    private var compactToolbar: Bool { toolbarWidth < 660 }
    @AppStorage("tvExternalChannelList") private var externalChannels = false
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @State private var workspaceRecordingCount = 0
    @State private var managementRefreshID = UUID()
    private var videoAvailable: Bool { focusedID != nil || monitor.viewingMode == .recordings && recordingSection == .recordings && recordings.selected != nil && recordings.playbackRequested }
    private var videoOnly: Bool { playbackWindow.fullScreen && videoAvailable }
    private var keyboardTarget: PlayerTransportTarget? {
        switch monitor.viewingMode {
        case .recordings where recordingSection == .recordings && recordings.playbackRequested:
            return .recording(recordings)
        case .tv where monitor.connected && !monitor.paused && monitor.timeshiftMode != .off:
            return focusedLivePlayback.map(PlayerTransportTarget.timeshift)
        default:
            return nil
        }
    }
    private var channelDrawerContext: PlaybackWindow.ChannelDrawerContext? {
        guard monitor.viewingMode == .tv, externalChannels,
              let focusedID, monitor.tuners.contains(where: { $0.id == focusedID }) else { return nil }
        return .init(monitor: monitor, serverID: fleet.activeID, logosOnly: tvDrawerLogosOnly)
    }

    private var mediaSource: MediaPlaybackControls.Source? {
        if monitor.viewingMode == .recordings, recordings.playbackRequested, let item = recordings.selected {
            return .init(target: .recording(recordings), title: item.name)
        }
        if let tile = fleet.guideTile {
            let source = tile.server.monitor
            guard source.connected, !source.paused, source.timeshiftMode != .off,
                  let preview = source.preview(for: tile.tuner) else { return nil }
            return .init(target: .timeshift(source.player(for: tile.tuner.id)), title: preview.title)
        }
        guard case .timeshift(let player) = keyboardTarget,
              let tuner = monitor.tuners.first(where: { $0.id == focusedID }),
              let preview = monitor.preview(for: tuner) else { return nil }
        return .init(target: .timeshift(player), title: preview.title)
    }

    private var visible: [Tuner] {
        if let focusedID { return monitor.tuners.filter { $0.id == focusedID } }
        return monitor.tuners.filter { tuner in
            let physical = monitor.headerTuner(for: tuner)
            return !onlyBusy || monitor.preview(for: tuner) != nil || physical.hasOwnPreview || physical.hasEPG || physical.unresolvedTV || !physical.previews.isEmpty
        }
    }

    private var matchingTiles: [ServerFleet.Tile] {
        guard !mosaicSearch.isEmpty else { return fleet.tiles }
        return fleet.tiles.filter { tile in
            let source = tile.server.monitor
            let input = source.headerTuner(for: tile.tuner).input
            return [input.shortName, input.input, source.preview(for: tile.tuner)?.title, tile.server.profile.label]
                .compactMap { $0 }.contains { $0.localizedStandardContains(mosaicSearch) }
        }
    }

    private func isBusy(_ tile: ServerFleet.Tile) -> Bool {
        let source = tile.server.monitor
        let physical = source.headerTuner(for: tile.tuner)
        return (physical.input.subs ?? 0) > 0 || source.preview(for: tile.tuner) != nil || physical.hasOwnPreview ||
            physical.hasEPG || physical.unresolvedTV || !physical.previews.isEmpty
    }

    private var visibleTiles: [ServerFleet.Tile] {
        onlyBusy ? matchingTiles.filter(isBusy) : matchingTiles
    }

    private var groupedMosaic: Bool { fleet.hasMultipleServers && monitor.viewingMode == .mosaic && focusedID == nil }
    private var groupCounts: [Int] {
        fleet.nodes.map { node in visibleTiles.filter { $0.server.id == node.id }.count }
    }

    private func gridCanFit(columns: Int, size: CGSize) -> Bool {
        groupedFit(size: size) != nil
            ? GridFit.canFitGroups(counts: groupCounts, width: size.width, height: size.height, columns: columns)
            : GridFit.canFitMosaic(count: visibleTiles.count, width: size.width, height: size.height, columns: columns)
    }

    private func groupedFit(size: CGSize) -> GridFit? {
        guard groupedMosaic else { return nil }
        let counts = groupCounts
        let fit = GridFit.calculateGroups(counts: counts, width: size.width, height: size.height, preferredColumns: columns)
        return GridFit.canFitGroups(counts: counts, width: size.width, height: size.height, columns: fit.columns) ? fit : nil
    }

    private func mosaicFit(size: CGSize, count: Int) -> GridFit {
        GridFit.calculateMosaic(count: count, width: size.width, height: size.height, preferredColumns: columns)
    }

    private func fittedTiles(_ tiles: [ServerFleet.Tile], capacity: Int) -> [ServerFleet.Tile] {
        guard capacity < tiles.count else { return tiles }
        var previews = [ServerFleet.Tile](), busy = [ServerFleet.Tile](), idle = [ServerFleet.Tile]()
        for tile in tiles {
            if tile.server.monitor.preview(for: tile.tuner) != nil { previews.append(tile) }
            else if isBusy(tile) { busy.append(tile) }
            else { idle.append(tile) }
        }
        let visibleIDs = Set((previews + busy + idle).prefix(capacity).map(\.id))
        return tiles.filter { visibleIDs.contains($0.id) }
    }

    private var hiddenMosaicCount: Int {
        guard monitor.viewingMode == .mosaic, focusedID == nil, groupedFit(size: gridResize.size) == nil else { return 0 }
        let count = visibleTiles.count
        return max(0, count - mosaicFit(size: gridResize.size, count: count).capacity)
    }

    var body: some View {
        ZStack {
            if videoOnly, monitor.viewingMode == .recordings {
                ZStack {
                    Color.black
                    VideoSurface(playback: recordings.playback, onDoubleClick: playbackWindow.toggleFullScreen)
                    RecordingEpisodeEndView(library: recordings, playback: recordings.playback)
                }
                    .overlay(alignment: .bottom) {
                        if let item = recordings.selected {
                            FullScreenPlaybackOverlay(visibility: playbackWindow.controls) {
                                RecordingTransportView(library: recordings, playback: recordings.playback, item: item,
                                                       fullScreen: true, onEditingChanged: { playbackWindow.controls.interact($0) })
                            }
                        }
                    }.ignoresSafeArea()
            } else if videoOnly, let focusedID, let tuner = monitor.tuners.first(where: { $0.id == focusedID }) {
                ZStack {
                    Color.black
                    LiveVideoSurface(playback: monitor.player(for: focusedID), onDoubleClick: playbackWindow.toggleFullScreen)
                }.overlay(alignment: .bottom) {
                    FullScreenPlaybackOverlay(visibility: playbackWindow.controls) {
                        FullScreenLiveControls(monitor: monitor, tuner: tuner, playback: monitor.player(for: focusedID),
                                               serverID: fleet.activeID, choosingChannel: $choosingTVChannel,
                                               reverseChannelKeys: reverseChannelKeys)
                    }
                }.overlay(alignment: .topTrailing) {
                    ChannelNumberBadge(entry: playbackWindow.channelNumberEntry)
                }.ignoresSafeArea()
            } else {
                monitorContent
            }
        }
        .background(PlaybackWindowBridge(controller: playbackWindow, numberMonitor: monitor, keyboardTarget: keyboardTarget,
                                         focused: focusedID != nil,
                                         videoAvailable: videoAvailable,
                                         blocked: choosingTVChannel,
                                         leaveZoom: { fleet.leaveZoom() },
                                         previousChannel: {
                                             guard monitor.previousChannel != nil else { return false }
                                             monitor.playPreviousChannel()
                                             return true
                                         },
                                         switchChannel: { monitor.switchFocusedChannel(direction: $0) },
                                         toggleMute: { fleet.toggleMute() }))
        .onGeometryChange(for: CGFloat.self) { min(980, $0.size.width) } action: { toolbarWidth = $0 }
        .toolbar { mainToolbar }
        .toolbarBackground(WorkspacePalette.chrome, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbar(videoOnly ? .hidden : .visible, for: .windowToolbar)
        .environmentObject(playbackWindow)
        .onAppear { playbackWindow.restoreMiniPlayer(using: fleet) }
        .onChange(of: mediaSource, initial: true) { _, source in playbackWindow.mediaControls.follow(source) }
        .onDisappear { playbackWindow.mediaControls.follow(nil) }
        .onChange(of: recordings.playbackRequested) { _, playing in
            if playing { playbackWindow.focusPlayerAfterOpeningRecording() }
        }
        .onChange(of: liveContext, initial: true) { _, context in
            playbackWindow.setLiveContext(context)
        }
        .onChange(of: channelDrawerContext, initial: true) { _, context in
            playbackWindow.setChannelDrawerContext(context)
        }
        .task(id: fleet.activeID + "/" + monitor.viewingMode.rawValue) {
            guard monitor.viewingMode == .recordings else { return }
            await RecordingPolling.run(updatePlayback: { await recordings.updatePlayback() },
                                       refreshCatalogue: { await recordings.refresh(background: true) })
        }
    }

    private var monitorContent: some View {
        let mode = monitor.viewingMode
        let tvTuner = mode == .tv ? visible.first : nil
        let contentInset: CGFloat = mode == .recordings ? 0 : mode == .mosaic ? 16 : 10
        return VStack(spacing: 0) {
            if monitor.viewingMode != .recordings, let error = monitor.error {
                notice(error.localizedDescription, symbol: "exclamationmark.triangle", color: ThemeColors.warning)
            } else if monitor.viewingMode != .recordings, let warning = monitor.catalogWarning {
                notice(warning.localizedDescription, symbol: "exclamationmark.triangle", color: ThemeColors.warning)
            }
            UpdateBanner(updater: updater)
            if let allocation = monitor.tunerAllocation {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: monitor.busyTunerCount >= allocation.targetCount ? "checkmark.circle" : "info.circle")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.text("allocationOccupancy", String(monitor.busyTunerCount), String(allocation.targetCount)))
                            .font(.callout.weight(.medium))
                        Text(L10n.text("allocationDetails", String(allocation.assignments.count)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button { monitor.dismissTunerAllocation() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel(L10n.text("dismissAllocation"))
                }.padding(.horizontal, 18).padding(.bottom, 10)
            }

            if mode == .mosaic {
                mosaicBar(compact: toolbarWidth < 840)
            } else if mode == .tv && tvTuner == nil {
                WorkspaceHeaderRow {
                    WorkspaceSearch(title: L10n.text("tvChannelListSearch"), text: .constant(""))
                        .disabled(true)
                    Spacer(minLength: 0)
                }
            }

            Group {
                if monitor.viewingMode == .epg {
                    ProgrammeGuideView(monitor: monitor, session: monitor.guideSession, refreshTrigger: monitor.guideRefreshID,
                                       guideServerID: fleet.activeID, timeZoneForServer: { id in
                                           fleet.nodes.first { $0.id == id }?.profile.timerTimeZone ?? .autoupdatingCurrent
                                       }, compact: toolbarWidth < 920, iconFilters: toolbarWidth < 780,
                                       liveStream: fleet.guideStream,
                                       hasLiveStream: fleet.guideTile != nil,
                                       playChannel: { fleet.playGuideChannel($0) },
                                       liveTile: inlineGuideTile.map { tile in
                        AnyView(GuideLivePreview(tuner: tile.tuner, monitor: tile.server.monitor,
                                                 playback: tile.server.monitor.player(for: tile.tuner.id),
                                                 stop: fleet.stopGuideStream, openTV: fleet.openGuideStreamInTV)
                            .id(tile.id))
                    }).id(ObjectIdentifier(monitor.guideSession))
                } else {
                GeometryReader { geometry in
                Group {
                if monitor.viewingMode == .recordings {
                    RecordingsView(library: recordings, monitor: monitor, fleet: fleet,
                                   section: $recordingSection, serverFilter: $recordingServerFilter, totalCount: $workspaceRecordingCount,
                                   managementRefreshID: $managementRefreshID)
                } else if let tvTuner {
                    TVWorkspace(monitor: monitor, channelSearch: playbackWindow.channelDrawer.channelSearch,
                                tuner: tvTuner, serverID: fleet.activeID, contentInset: contentInset,
                                externalChannels: externalChannels, choosingChannel: $choosingTVChannel,
                                togglePause: fleet.togglePause)
                        .id(fleet.activeID)
                } else if let fit = groupedFit(size: geometry.size) {
                    ScrollView(.vertical) {
                        VStack(spacing: 8) {
                            ForEach(fleet.nodes) { node in
                                let tiles = visibleTiles.filter { $0.server.id == node.id }
                                VStack(spacing: 0) {
                                    serverSectionHeader(node)
                                    if !tiles.isEmpty {
                                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(fit.width), spacing: GridFit.gap), count: fit.columns), alignment: .center, spacing: GridFit.gap) {
                                            ForEach(tiles) { tile in
                                                mosaicTile(tile, width: fit.width)
                                                    .frame(width: fit.width, height: max(90, fit.height))
                                            }
                                        }
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .top)
                    }
                } else if monitor.viewingMode == .mosaic && focusedID == nil && !fleet.tiles.isEmpty {
                    if visibleTiles.isEmpty {
                        placeholder(title: L10n.text(mosaicSearch.isEmpty ? "allIdle" : "noMatchingTuners"), detail: L10n.text(mosaicSearch.isEmpty ? "allIdleDetail" : "changeMosaicFilter"), symbol: "tv", loading: false)
                    } else {
                        let tiles = visibleTiles
                        let fit = mosaicFit(size: geometry.size, count: tiles.count)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(fit.width), spacing: GridFit.gap), count: fit.columns), alignment: .center, spacing: GridFit.gap) {
                            ForEach(fittedTiles(tiles, capacity: fit.capacity)) { tile in
                                mosaicTile(tile, width: fit.width, serverName: fleet.hasMultipleServers ? tile.server.profile.label : nil)
                                    .frame(width: fit.width, height: fit.height)
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    }
                } else if monitor.loading && monitor.tuners.isEmpty {
                    placeholder(title: L10n.text("connectingServer"), detail: L10n.text("loadingTuners"), symbol: "antenna.radiowaves.left.and.right", loading: true)
                } else if monitor.tuners.isEmpty {
                    placeholder(title: monitor.error == nil ? L10n.text("noTuners") : L10n.text("connectionUnavailable"), detail: L10n.text("checkSettings"), symbol: "antenna.radiowaves.left.and.right.slash", loading: false)
                } else if visible.isEmpty {
                    placeholder(title: L10n.text(mosaicSearch.isEmpty ? "allIdle" : "noMatchingTuners"), detail: L10n.text(mosaicSearch.isEmpty ? "allIdleDetail" : "changeMosaicFilter"), symbol: "tv", loading: false)
                } else if let focusedID, let tuner = visible.first(where: { $0.id == focusedID }) {
                    FocusedTunerView(monitor: monitor, tuner: tuner, tile: AnyView(
                        TunerTile(tuner: tuner, monitor: monitor, playback: monitor.player(for: tuner.id), focused: true,
                                  videoDoubleClick: playbackWindow.toggleFullScreen) {
                            fleet.setMode(.mosaic)
                        }
                    ))
                } else {
                    let fit = GridFit.calculate(count: visible.count, width: geometry.size.width, height: geometry.size.height, preferredColumns: focusedID == nil ? columns : 1)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(fit.width), spacing: GridFit.gap), count: fit.columns), alignment: .center, spacing: GridFit.gap) {
                        ForEach(visible) { tuner in
                            mosaicTile(.init(server: fleet.activeNode, tuner: tuner), width: fit.width)
                                .frame(width: fit.width, height: fit.height)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                }
                }
                .onAppear { gridResize.update(geometry.size, immediately: true) }
                .onChange(of: geometry.size) { _, size in
                    gridResize.update(size)
                }
                }
                }
            }
            .padding(.horizontal, tvTuner == nil && mode != .epg ? contentInset : 0)
            .padding(.top, mode == .mosaic || (mode == .tv && tvTuner == nil) ? 8 : 0)
            .padding(.bottom, mode == .recordings ? 0 : mode == .tv ? 6 : 14)

            Divider()
            HStack(spacing: 7) {
                Circle().fill(connectionColor).frame(width: 8, height: 8)
                Text(connectionLabel).fontWeight(.medium)
                Text("·")
                if monitor.viewingMode == .recordings {
                    Text(recordingCountLabel(workspaceRecordingCount))
                    Text("·")
                    Text(L10n.text("noLiveStreams"))
                    Spacer()
                    if recordings.playbackRequested, let item = recordings.selected {
                        RecordingPlaybackStatus(playback: recordings.playback, item: item)
                    }
                } else {
                    if monitor.connection.isRemote {
                        Text(L10n.text(monitor.liveCount == 1 ? "previewCountOne" : "previewCountMany", String(monitor.liveCount)))
                    } else {
                        TunerStatusSummary(monitor: monitor, fleet: fleet, compact: compactToolbar)
                    }
                    Spacer()
                    StreamThroughputView(fleet: fleet)
                    if hiddenMosaicCount > 0 {
                        Text("·")
                        Text(L10n.text("mosaicHiddenTuners", String(hiddenMosaicCount)))
                    } else if !compactToolbar, let update = monitor.lastUpdate {
                        Text("·")
                        Text(L10n.text("updatedAt", L10n.time(update, seconds: false, format: clockFormat)))
                    }
                }
            }
            .font(.system(size: 13)).lineLimit(1)
            .padding(.horizontal, compactToolbar ? 12 : 20).frame(height: 39)
            .background(WorkspacePalette.chrome)
        }
        .background(Color(nsColor: WorkspacePalette.canvas))
        .onChange(of: mode) { _, _ in playbackWindow.channelDrawer.channelSearch.query = "" }
        .onChange(of: fleet.activeID) { _, _ in playbackWindow.channelDrawer.channelSearch.query = "" }
        .onChange(of: monitor.focusedID) { _, _ in choosingTVChannel = false }
        .onChange(of: monitor.pollingSeconds) { _, seconds in fleet.setPollingSeconds(seconds) }
        .onChange(of: language.language) { _, _ in monitor.updateProgramme() }
    }

    @ToolbarContentBuilder private var mainToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 3 + 5 * toolbarExpansion) {
                Text("Tunerfenster").font(.system(size: 17, weight: .bold)).foregroundStyle(Color(nsColor: WorkspacePalette.ink))
                if !compactToolbar {
                    Text(AppInfo.version)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                }
                Divider().frame(height: 20).padding(.horizontal, 5)
                modeTabs
            }.fixedSize().padding(.leading, 2 + 10 * toolbarExpansion).padding(.vertical, 2)
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible, placement: .automatic)
        } else {
            ToolbarItem(placement: .automatic) { Spacer() }
        }
        ToolbarItem(placement: .primaryAction) {
            serverControls.accessibilityElement(children: .contain)
        }
    }

    private var modeTabs: some View {
        ForEach(monitor.supportedViewingModes) { mode in
            WorkspaceTab(title: mode.title, symbol: mode.symbol, selected: mode == monitor.viewingMode,
                         symbolFraction: compactToolbar ? 1 : toolbarExpansion, horizontalInset: 6 + 12 * toolbarExpansion,
                         iconOnly: compactToolbar) {
                fleet.setMode(mode)
            }
        }
    }

    private var serverControls: some View {
        HStack(spacing: 8) {
            Circle().fill(monitor.connected ? Color(nsColor: WorkspacePalette.connected) : .orange).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Menu {
                ForEach(fleet.nodes) { node in
                    Button { fleet.activate(node.id) } label: {
                        if node.id == fleet.activeID { Label(node.profile.label, systemImage: "checkmark") }
                        else { Text(node.profile.label) }
                    }
                    .disabled(!node.profile.matches(node.monitor.configuredConnection))
                }
            } label: {
                Text(fleet.activeNode.profile.label).lineLimit(1)
                    .frame(maxWidth: compactToolbar ? 72 : 96 + 94 * toolbarExpansion)
            }.fixedSize().help(L10n.text("selectServerHelp"))
                .accessibilityValue(L10n.text(monitor.connected ? "connected" : "disconnected"))
            Divider().frame(height: 18)
            Button(action: showSearch) { Image(systemName: "magnifyingglass") }
                .help(AppShortcut.search.help(L10n.text("globalSearchTitle"), shortcuts: shortcuts)).accessibilityLabel(L10n.text("globalSearchTitle"))
                .accessibilityIdentifier("openGlobalSearch")
            Button { showSettings(fleet.active.connected ? .general : .server) } label: { Image(systemName: "gearshape") }
                .help(L10n.text("settings")).accessibilityLabel(L10n.text("settings"))
                .accessibilityIdentifier("openSettings")
            WorkspaceActionsMenu {
                let menu = NSMenu()
                menu.addAction(L10n.text("fullScreen"), perform: playbackWindow.toggleFullScreen)
                menu.addAction(L10n.text("refresh"), perform: refreshWorkspace)
                if monitor.supportedViewingModes.contains(.recordings) {
                    menu.addAction(L10n.text("managementTitle")) { recordingSection = .planned; fleet.setMode(.recordings) }
                }
                if monitor.canSelectFocusedTuner {
                    let tuners = menu.addSubmenu(L10n.text("tvTuner"))
                    for tuner in monitor.tunersByDisplayedInput {
                        tuners.addAction(monitor.headerTuner(for: tuner).input.shortName, selected: focusedID == tuner.id) {
                            monitor.selectFocusedTuner(tuner.id)
                        }
                    }
                }
                menu.addItem(.separator())
                let appearances = menu.addSubmenu(L10n.text("appearance"))
                for value in AppAppearance.allCases {
                    appearances.addAction(value.title, selected: appearance == value) { appearance = value }
                }
                let languages = menu.addSubmenu(L10n.text("language"))
                for value in AppLanguage.allCases {
                    languages.addAction(value.name, selected: language.language == value) { language.language = value }
                }
                let intervals = menu.addSubmenu(L10n.text("intervalMenu"))
                for seconds in Set(PollingInterval.presets + [monitor.pollingSeconds]).sorted() {
                    intervals.addAction(L10n.text("seconds", String(seconds)), selected: seconds == monitor.pollingSeconds) {
                        monitor.setPollingSeconds(seconds)
                    }
                }
                intervals.addItem(.separator())
                intervals.addAction(L10n.text("customInterval")) { showSettings(.reception) }
                return menu
            }.frame(width: 24, height: 28)
        }.buttonStyle(.borderless)
    }

    private var connectionColor: Color {
        fleet.nodes.allSatisfy { $0.monitor.connected } ? Color(nsColor: WorkspacePalette.connected) : .orange
    }
    private var connectionLabel: String {
        L10n.text(fleet.nodes.allSatisfy { $0.monitor.connected } ? "connected" :
                    fleet.nodes.contains { $0.monitor.connected } ? "someServersOffline" : "disconnected")
    }

    private func refreshWorkspace() {
        switch monitor.viewingMode {
        case .epg: monitor.guideRefreshID = UUID()
        case .recordings:
            managementRefreshID = UUID()
            if recordingSection == .recordings { Task { await recordings.refresh() } }
        case .mosaic, .tv: fleet.refreshAll()
        }
    }

    private func mosaicBar(compact: Bool) -> some View {
        WorkspaceHeaderRow(spacing: compact ? 6 : 10, tight: toolbarWidth < 660) {
            if focusedID == nil {
                WorkspaceSearch(title: L10n.text("mosaicSearch"), text: $mosaicSearch)
                let busyCount = matchingTiles.filter(isBusy).count
                WorkspaceSegmentedPicker(title: L10n.text("allTuners"), values: [false, true], selection: $onlyBusy) { busy in
                    L10n.text(busy ? "busy" : "all") + " " + String(busy ? busyCount : matchingTiles.count)
                }.frame(minWidth: 146, idealWidth: 182, maxWidth: 196)
                if !compact { Divider().frame(height: 26) }
                let automatic = columns == 0 || !gridCanFit(columns: columns, size: gridResize.size)
                WorkspaceMenu(title: automatic ? L10n.text("autoFit") : (columns == 1 ? L10n.text("oneColumn") : L10n.text("columnCount", String(columns))),
                              symbol: "square.grid.2x2", iconOnly: compact) {
                    Picker(L10n.text("columns"), selection: $columns) {
                        Text(L10n.text("autoFit")).tag(0)
                        ForEach(1...6, id: \.self) { n in
                            Text(n == 1 ? L10n.text("oneColumn") : L10n.text("columnCount", String(n))).tag(n)
                                .disabled(!gridCanFit(columns: n, size: gridResize.size))
                        }
                    }
                }.fixedSize().help(L10n.text("gridHelp"))
            }
            Spacer(minLength: 0)
            if compact {
                channelControls.labelStyle(.iconOnly).fixedSize()
            } else {
                ViewThatFits(in: .horizontal) {
                    channelControls.fixedSize()
                    channelControls.labelStyle(.iconOnly).fixedSize()
                }
            }
            Button(action: fleet.togglePause) { Image(systemName: monitor.paused ? "play.fill" : "pause.fill") }
                .accessibilityLabel(L10n.text(monitor.paused ? "resume" : "pause"))
                .help(AppShortcut.pause.help(L10n.text(monitor.paused ? "resumeHelp" : "pauseHelp"), shortcuts: shortcuts))
            WorkspaceRefreshButton(action: refreshWorkspace).disabled(monitor.paused)
        }
    }

    private func mosaicTile(_ tile: ServerFleet.Tile, width: CGFloat, serverName: String? = nil) -> some View {
        TunerTile(tuner: tile.tuner, monitor: tile.server.monitor, playback: tile.server.monitor.player(for: tile.tuner.id),
                  focused: false, serverName: serverName, tileWidth: width,
                  videoDoubleClick: { fleet.openInTV(tile) }, toggleFocus: { fleet.focus(tile) })
    }

    private func serverSectionHeader(_ node: ServerFleet.Node) -> some View {
        HStack(spacing: 10) {
            Circle().fill(node.monitor.connected ? Color.green : Color.orange).frame(width: 7, height: 7)
                .accessibilityLabel(L10n.text(node.monitor.connected ? "connected" : "disconnected"))
            Text(node.profile.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .help(node.profile.label)
            TunerStatusSummary(monitor: node.monitor, fleet: fleet, perServer: true)
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Button { node.monitor.occupyAllTuners() } label: {
                        Label(L10n.text("occupyAllTuners"), systemImage: "antenna.radiowaves.left.and.right")
                    }.help(L10n.text("occupyAllTunersHelp")).disabled(!node.monitor.canOccupyAllTuners)
                    Button { node.monitor.followAll() } label: {
                        Label(L10n.text("followAll"), systemImage: "arrow.triangle.2.circlepath")
                    }.help(L10n.text("followAllHelp")).disabled(node.monitor.savedManual.isEmpty)
                }.fixedSize()
                HStack(spacing: 8) {
                    Button { node.monitor.occupyAllTuners() } label: { Image(systemName: "antenna.radiowaves.left.and.right") }
                        .help(L10n.text("occupyAllTunersHelp")).accessibilityLabel(L10n.text("occupyAllTuners"))
                        .disabled(!node.monitor.canOccupyAllTuners)
                    Button { node.monitor.followAll() } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                        .help(L10n.text("followAllHelp")).accessibilityLabel(L10n.text("followAll"))
                        .disabled(node.monitor.savedManual.isEmpty)
                }.fixedSize()
            }
        }.frame(height: 40).padding(.horizontal, 4)
    }

    private var channelControls: some View {
        HStack(spacing: 8) {
            if let tuner = monitor.tuners.first(where: { $0.id == focusedID }) {
                Button { monitor.switchFocusedChannel(direction: -1) } label: { Image(systemName: "chevron.up") }
                    .help(L10n.text("previousChannelHelp", reverseChannelKeys ? "↓" : "↑")).accessibilityLabel(L10n.text("previousChannel"))
                    .disabled(!monitor.canSwitchFocusedChannel)
                Button { monitor.switchFocusedChannel(direction: 1) } label: { Image(systemName: "chevron.down") }
                    .help(L10n.text("nextChannelHelp", reverseChannelKeys ? "↑" : "↓")).accessibilityLabel(L10n.text("nextChannel"))
                    .disabled(!monitor.canSwitchFocusedChannel)
                ChannelSelectionButton(monitor: monitor, tuner: tuner, presented: $choosingTVChannel,
                                       title: L10n.text("chooseChannel"))
            }
            if monitor.viewingMode == .mosaic {
                Button { fleet.occupyAll() } label: {
                    Label(L10n.text("occupyAllTuners"), systemImage: "antenna.radiowaves.left.and.right")
                }.help(L10n.text("occupyAllTunersHelp")).disabled(!fleet.nodes.contains { $0.monitor.canOccupyAllTuners })
                Button { fleet.followAll() } label: { Label(L10n.text("followAll"), systemImage: "arrow.triangle.2.circlepath") }
                    .help(L10n.text(fleet.hasMultipleServers ? "followAllServersHelp" : "followAllHelp"))
                    .disabled(fleet.nodes.allSatisfy { $0.monitor.savedManual.isEmpty })
                if focusedID != nil {
                    Button { fleet.setMode(.mosaic) } label: {
                        Label(L10n.text("allTuners"), systemImage: "square.grid.3x3")
                    }
                }
            }
            if monitor.paused { Label(L10n.text("paused"), systemImage: "pause.fill").font(.caption).foregroundStyle(ThemeColors.warning) }
        }
    }

    private func notice(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.callout).textSelection(.enabled)
            Spacer(minLength: 8)
            Button(L10n.text("settings")) { showSettings(.server) }
        }.padding(12).background(color.opacity(0.09)).padding(.horizontal, 14).padding(.bottom, 10)
    }

    private func placeholder(title: String, detail: String, symbol: String, loading: Bool) -> some View {
        VStack(spacing: 14) {
            if loading { ProgressView().controlSize(.large) }
            else { Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.secondary) }
            Text(title).font(.title2.weight(.medium))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 430)
            if monitor.tuners.isEmpty && !loading { Button(L10n.text("openSettings")) { showSettings(.server) } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TunerTile: View {
    @Environment(\.workspaceAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var language = LanguageStore.shared
    let tuner: Tuner
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    let focused: Bool
    var serverName: String? = nil
    var tileWidth: CGFloat = .infinity
    private var compact: Bool { !focused && tileWidth < 185 }
    private var chromeExpansion: CGFloat { focused ? 1 : layoutProgress(tileWidth, from: 148, to: 210) }
    let videoDoubleClick: () -> Void
    let toggleFocus: () -> Void
    @State private var choosingChannel = false
    @State private var showingReception = false
    @State private var showingStatistics = false
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0

    private var preview: Preview? { monitor.preview(for: tuner) }
    private var headerTuner: Tuner { monitor.headerTuner(for: tuner) }

    @ViewBuilder private var windowAction: some View {
        if let preview, active {
            Button {
                monitor.tvWindows?.open(monitor, preview: preview, tileID: focused ? nil : tuner.id)
            } label: {
                Label(L10n.text(monitor.isDetached(tuner) ? "showTVWindow" : focused ? "openInTVWindow" : "detachTVWindow"),
                      systemImage: "macwindow.on.rectangle")
            }
        }
    }

    private var active: Bool { preview != nil && monitor.connected && !monitor.paused }
    private var stateKey: String {
        if !monitor.connected { return "offline" }
        if monitor.paused { return "paused" }
        if monitor.manual[tuner.id] != nil { return "manualMode" }
        if monitor.savedManual[tuner.id] != nil { return "savedChannelMissing" }
        if preview != nil { return "followingMode" }
        if headerTuner.hasOwnPreview { return "ownPreview" }
        if headerTuner.unresolvedTV || !headerTuner.previews.isEmpty { return "unmappedTV" }
        return headerTuner.hasEPG ? "EPG" : "idle"
    }
    private var state: String { stateKey == "EPG" ? "EPG" : L10n.text(stateKey) }
    private var shortState: String {
        switch stateKey {
        case "manualMode": return "M"
        case "idle": return "F"
        default: return state
        }
    }
    private var stateColor: Color {
        if !monitor.connected || monitor.paused || headerTuner.unresolvedTV || monitor.savedManual[tuner.id] != nil && preview == nil { return ThemeColors.warning }
        return preview != nil || headerTuner.hasOwnPreview ? ThemeColors.active : .secondary
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(headerTuner.input.shortName)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .truncationMode(.middle).minimumScaleFactor(compact ? 0.8 : 1)
                    .help(headerTuner.input.input)
                    .accessibilityLabel(headerTuner.input.shortName)
                if active, preview?.encrypted == true {
                    Image(systemName: "key.horizontal.fill").font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help(L10n.text("encryptedStream")).accessibilityLabel(L10n.text("encryptedStream"))
                        .accessibilityIdentifier("encryptedStream/\(tuner.id)")
                }
                if monitor.viewingMode == .tv || (!focused && monitor.viewingMode == .mosaic),
                   monitor.recordingInputIDs.contains(headerTuner.id) {
                    Image(systemName: "circle.fill").font(.system(size: 8))
                        .foregroundStyle(ThemeColors.recording)
                        .help(L10n.text("recordingActive")).accessibilityLabel(L10n.text("recordingActive"))
                        .accessibilityIdentifier("tunerRecording/\(headerTuner.id)")
                }
                Spacer(minLength: 0)
                Group {
                    if stateKey == "manualMode" {
                        if monitor.viewingMode == .mosaic {
                            Button { monitor.choose(nil, for: tuner) } label: {
                                Text(shortState).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(L10n.text("automaticFollow"))
                            .accessibilityLabel(L10n.text("automaticFollow"))
                        }
                    } else if !focused && stateKey == "followingMode" {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .help(state).accessibilityLabel(state)
                    } else if focused || stateKey != "idle" {
                        Text(shortState).lineLimit(1)
                            .help(state).accessibilityLabel(state)
                    }
                }.font(.system(size: 10, weight: .semibold)).foregroundStyle(stateColor)
                    .fixedSize(horizontal: true, vertical: false)
                if compact {
                    Menu {
                        Button(L10n.text("chooseChannel")) { choosingChannel = true }
                        Button(L10n.text("receptionDetails")) { showingReception = true }
                        Button(L10n.text("enlargeTuner"), action: toggleFocus)
                        windowAction
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 22, height: 20)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .accessibilityLabel(L10n.text("moreActions")).help(L10n.text("moreActions"))
                } else {
                    Button { choosingChannel.toggle() } label: { Image(systemName: "list.bullet") }
                        .buttonStyle(.plain).help(L10n.text("chooseChannel"))
                        .accessibilityLabel(L10n.text("chooseChannelFor", headerTuner.input.shortName))
                    Button { showingReception.toggle() } label: { Image(systemName: "info.circle") }
                        .buttonStyle(.plain).help(L10n.text("receptionDetails"))
                        .accessibilityLabel(L10n.text("receptionFor", headerTuner.input.shortName))
                    if monitor.viewingMode != .tv { Button(action: toggleFocus) {
                        Image(systemName: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }.buttonStyle(.plain).help(focused ? L10n.text("showAllTuners") : L10n.text("enlargeTuner"))
                        .accessibilityLabel(focused ? L10n.text("showAllTuners") : L10n.text("enlargeNamedTuner", headerTuner.input.shortName)) }
                }
                if focused {
                    Button { showingStatistics.toggle() } label: {
                        Image(systemName: "chart.bar.xaxis")
                            .foregroundStyle(showingStatistics ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain).disabled(!active)
                    .help(L10n.text(showingStatistics ? "hideStreamStatistics" : "showStreamStatistics"))
                    .accessibilityLabel(L10n.text(showingStatistics ? "hideStreamStatistics" : "showStreamStatistics"))
                    .accessibilityValue(L10n.text(showingStatistics ? "visible" : "hidden"))
                }
            }.padding(.horizontal, 6 + 4 * chromeExpansion).frame(height: 23 + 5 * chromeExpansion)
            .popover(isPresented: $choosingChannel, arrowEdge: .bottom) {
                ChannelSelectionView(monitor: monitor, tuner: tuner) { choosingChannel = false }
            }
            .popover(isPresented: $showingReception, arrowEdge: .bottom) {
                ReceptionDetailsView(monitor: monitor, tuner: tuner)
            }

            ZStack {
                if stateKey == "idle" { Color(nsColor: WorkspacePalette.idle) } else { Color.black }
                if monitor.isDetached(tuner) && active {
                    windowAction.buttonStyle(.plain)
                } else if active {
                    LiveVideoSurface(playback: playback, focused: focused, onDoubleClick: videoDoubleClick)
                    if !playback.isPlaying {
                        VStack(spacing: 7) {
                            if playback.status.contains("…") { ProgressView().controlSize(.small) }
                            Text(playback.status).font(.caption).foregroundStyle(.white).multilineTextAlignment(.center)
                        }
                        .padding(6)
                        .background { VideoBackdrop().clipShape(RoundedRectangle(cornerRadius: 5)) }
                        .padding(6).allowsHitTesting(false)
                    }
                    VStack {
                        if !focused && monitor.showsRoutingNote(for: tuner) {
                            Text(L10n.text("previewVia", manualSources)).font(.system(size: 10))
                                .lineLimit(1).help(L10n.text("manualRoutingNote"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background { VideoControlsBackground(edge: .top) }
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            if monitor.manual[tuner.id] == nil && monitor.followingPreviews(for: tuner).count > 1 {
                                Menu {
                                    ForEach(monitor.followingPreviews(for: tuner)) { item in
                                        Button(item.title) { monitor.select(item, for: tuner) }
                                    }
                                } label: { Text(preview?.title ?? "TV").lineLimit(1) }
                                .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                                .help(L10n.text("selectPreviewHelp"))
                            } else {
                                Text(preview?.title ?? "").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            }
                            if focused, playback.isPlaying, playback.watchingLive {
                                LiveIndicator(onVideo: true)
                            }
                            Spacer(minLength: 4)
                            if focused { PlaybackTrackMenu(playback: playback, compact: true, live: true).buttonStyle(.plain) }
                            Button { monitor.toggleAudio(tuner.id) } label: {
                                Image(systemName: monitor.audioID == tuner.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            }.buttonStyle(.plain).help(monitor.audioID == tuner.id ? L10n.text("muteHelp") : L10n.text("unmuteHelp"))
                                .accessibilityValue(L10n.text(monitor.audioID == tuner.id ? "audioOn" : "audioMuted"))
                                .accessibilityLabel(L10n.text("audioForChannel", preview?.title ?? headerTuner.input.shortName))
                        }
                        .padding(.horizontal, 9).padding(.vertical, focused ? 3 : 7)
                        .background { VideoControlsBackground(edge: .bottom) }
                    }
                } else if stateKey == "idle" {
                    Button { choosingChannel = true } label: {
                        if compact {
                            Label(L10n.text("freeTuner"), systemImage: "display").font(.callout.weight(.medium))
                                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        } else {
                            VStack(spacing: 5) {
                                Image(systemName: "display").font(.system(size: 26))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                                            .padding(2).background(Color(nsColor: WorkspacePalette.idle)).offset(x: 6)
                                    }.accessibilityHidden(true)
                                Text(L10n.text("freeTuner")).font(.headline)
                                Text(L10n.text("chooseChannel")).font(.system(size: 13)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        }
                    }.buttonStyle(.plain).help(L10n.text("chooseChannel"))
                } else {
                    VStack(spacing: compact ? 3 : 6) {
                        Image(systemName: !monitor.connected ? "wifi.slash" : headerTuner.hasOwnPreview ? "play.rectangle" : headerTuner.hasEPG ? "list.bullet.rectangle" : "tv")
                            .font(.system(size: compact ? 18 : 22, weight: .light)).foregroundStyle(Color(white: 0.48))
                        Text(idleTitle).font(.system(size: 12)).foregroundStyle(Color(white: 0.7))
                            .lineLimit(compact ? 1 : nil)
                        if headerTuner.hasEPG && !headerTuner.hasOwnPreview && monitor.connected && !monitor.paused {
                            Text(L10n.text("epgNoVideo")).font(.system(size: 10)).foregroundStyle(Color(white: 0.58))
                                .lineLimit(compact ? 1 : nil)
                        }
                    }.padding(compact ? 4 : 8).multilineTextAlignment(.center)
                        .onTapGesture(count: 2, perform: focused ? videoDoubleClick : toggleFocus)
                }
            }
            .overlay(alignment: .topLeading) {
                if focused && active && showingStatistics {
                    StreamStatisticsOverlay(playback: playback) { showingStatistics = false }
                        .padding(10).padding(.bottom, 36)
                }
            }
            .environment(\.colorScheme, stateKey == "idle" ? scheme : .dark)
            .foregroundStyle(stateKey == "idle" ? Color.primary : .white)
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .contentShape(Rectangle())

            if !focused && stateKey != "idle" {
            Group {
                if let input = monitor.sources(for: tuner).only, input.stream != nil {
                    ViewThatFits(in: .horizontal) {
                        receptionRow(input: input, showSignal: true)
                        receptionRow(input: input, showSignal: false)
                        Text(compactReceptionSummary).fixedSize()
                        Text(monitor.displayedMultiplex(for: tuner)?.frequencyLabel ?? receptionLine(includeSignal: false, includeBitrate: false)).lineLimit(1)
                    }
                } else {
                    Text(receptionLine(includeSignal: false, includeBitrate: false)).lineLimit(1)
                }
            }.font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6 + 4 * chromeExpansion).frame(height: 18 + 6 * chromeExpansion)
                .help(receptionHelp)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(receptionHelp)
            }
        }
        .background(Color(nsColor: WorkspacePalette.panel))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: !focused && monitor.audioID == tuner.id ? accent.workspace.link : WorkspacePalette.panelBorder), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(headerTuner.input.shortName), \(state), \(preview?.title ?? "")")
        .contextMenu { windowAction }
    }

    private var manualSources: String {
        let sources = monitor.sources(for: tuner)
        return sources.isEmpty ? L10n.text("tunerPending") : sources.map(\.shortName).joined(separator: ", ")
    }

    private var receptionSummary: String {
        monitor.displayedMultiplex(for: tuner)?.summary(switchMHz: switchMHz) ??
            (monitor.manual[tuner.id] == nil ? headerTuner.input.stream : nil) ?? L10n.text("noActiveMultiplex")
    }

    private func receptionLine(includeSignal: Bool, includeBitrate: Bool) -> String {
        var parts = [serverName, receptionSummary].compactMap { $0 }
        if let input = monitor.sources(for: tuner).only, input.stream != nil {
            if includeSignal { parts.append(input.signalLabel) }
            if includeBitrate { parts.append(L10n.text("bitrate", L10n.decimal((input.bps ?? 0) / 1_000_000))) }
        }
        return parts.joined(separator: " · ")
    }

    private func receptionRow(input: Input, showSignal: Bool) -> some View {
        HStack(spacing: 5) {
            Text(compactReceptionSummary).fixedSize()
            Spacer(minLength: 5)
            if showSignal { Text(input.compactSignal).fixedSize() }
            Text(L10n.text("bitrate", L10n.decimal((input.bps ?? 0) / 1_000_000))).fixedSize()
        }
    }

    private var compactReceptionSummary: String {
        guard let multiplex = monitor.displayedMultiplex(for: tuner), let frequency = multiplex.frequencyLabel else {
            return receptionLine(includeSignal: false, includeBitrate: false)
        }
        let band = [multiplex.isSatellite ? multiplex.polarisation : nil, multiplex.band(switchMHz: switchMHz)]
            .compactMap { $0 }.joined(separator: "/")
        return [serverName, frequency, band.isEmpty ? nil : band].compactMap { $0 }.joined(separator: " ")
    }

    private var receptionHelp: String {
        let full = receptionLine(includeSignal: true, includeBitrate: true)
        guard monitor.sources(for: tuner).only?.stream == nil else { return full }
        return full + " · " + L10n.text(monitor.manual[tuner.id] == nil ? "waitingChannel" : "tunerPending")
    }

    private var idleTitle: String {
        if !monitor.connected { return L10n.text("connectionInterrupted") }
        if monitor.paused { return L10n.text("previewPaused") }
        if monitor.savedManual[tuner.id] != nil && preview == nil { return L10n.text("savedChannelMissingHelp") }
        if headerTuner.unresolvedTV || !headerTuner.previews.isEmpty { return L10n.text("channelUnmapped") }
        if headerTuner.hasOwnPreview { return L10n.text("ownPreviewActive") }
        return headerTuner.hasEPG ? (headerTuner.input.stream?.components(separatedBy: " in ").first ?? L10n.text("loadingEPG")) : L10n.text("tunerIdle")
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
