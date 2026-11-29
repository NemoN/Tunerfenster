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
    weak var fleet: ServerFleet?
    weak var updater: UpdateChecker?
    private var terminating = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let fleet else { return .terminateNow }
        if !terminating {
            terminating = true
            Task {
                for node in fleet.nodes { await node.monitor.recordings.prepareForTermination() }
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { fleet?.shutdown() }
    func applicationDidBecomeActive(_ notification: Notification) {
        LanguageStore.shared.localizeNativeMenus()
        Task { await updater?.check(automatically: true) }
    }
}

@main
struct TunerfensterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var fleet = ServerFleet()
    @StateObject private var updater = UpdateChecker()
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @Environment(\.openWindow) private var openWindow
    @State private var settingsVisible = false
    private var monitor: Monitor { fleet.active }

    init() {
        // Release verification runs the exact signed executable under its hardened
        // runtime, without opening streams or reading the TVHeadend password.
        let arguments = ProcessInfo.processInfo.arguments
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

    var body: some Scene {
        Window("Tunerfenster \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")", id: "main") {
            MonitorView(monitor: monitor, recordings: monitor.recordings, fleet: fleet, updater: updater, settingsVisible: $settingsVisible)
                .environment(\.locale, language.language.locale)
                .preferredColorScheme(appearance.colorScheme)
                .frame(minWidth: 700, minHeight: 460)
                .onAppear {
                    appearance.apply(); delegate.fleet = fleet; delegate.updater = updater
                    UpdateInstaller.shared.prepareForRelaunch = { [weak currentFleet = fleet] in
                        guard let currentFleet else { return }
                        for node in currentFleet.nodes { await node.monitor.recordings.prepareForTermination() }
                    }
                    fleet.start()
                }
                .onChange(of: appearance) { _, value in value.apply() }
                .task { await updater.runAutomaticChecks() }
                .sheet(isPresented: $settingsVisible) { ConnectionView(fleet: fleet, updater: updater) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1320, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button(L10n.text("settingsMenu")) { settingsVisible = true }.keyboardShortcut(",")
            }
            CommandGroup(after: .appInfo) {
                Button(L10n.text("checkForUpdates")) {
                    openWindow(id: "updates")
                    Task { await updater.check() }
                }.disabled(updater.isChecking)
            }
            CommandMenu(L10n.text("playbackMenu")) {
                Button(monitor.viewingMode == .recordings ? L10n.text("recordingTogglePause") : monitor.paused ? L10n.text("resume") : L10n.text("pauseAll")) {
                    if monitor.viewingMode == .recordings { monitor.recordings.togglePause() } else { fleet.togglePause() }
                }.keyboardShortcut("p").disabled(monitor.viewingMode == .epg)
                Button(L10n.text("refresh")) { Task {
                    if monitor.viewingMode == .epg { monitor.guideRefreshID = UUID() }
                    else if monitor.viewingMode == .recordings { await monitor.recordings.refresh() }
                    else { fleet.refreshAll() }
                } }.keyboardShortcut("r")
                Divider()
                Button(L10n.text("followAll")) { monitor.followAll() }.disabled(monitor.savedManual.isEmpty)
            }
            CommandMenu(L10n.text("viewingMode")) {
                Button(L10n.text("mosaicMode")) { fleet.setMode(.mosaic) }.keyboardShortcut("1")
                Button(L10n.text("tvMode")) { fleet.setMode(.tv) }.keyboardShortcut("2")
                Button(L10n.text("epgMode")) { fleet.setMode(.epg) }.keyboardShortcut("3")
                Button(L10n.text("recordingsMode")) { fleet.setMode(.recordings) }.keyboardShortcut("4")
                Divider()
                Menu(L10n.text("streamingPreview")) {
                    ForEach(StreamingProvider.allCases) { provider in
                        Button(provider.name) { openWindow(id: provider.rawValue) }
                    }
                }
            }
            CommandMenu(L10n.text("language")) {
                Picker(L10n.text("language"), selection: $language.language) {
                    ForEach(AppLanguage.allCases) { option in LanguageOption(language: option).tag(option) }
                }
            }
        }
        Window(L10n.text("softwareUpdates"), id: "updates") {
            UpdateView(updater: updater)
                .environment(\.locale, language.language.locale)
                .preferredColorScheme(appearance.colorScheme)
        }
        .windowResizability(.contentSize)
        Window(StreamingProvider.rtlPlus.name, id: StreamingProvider.rtlPlus.rawValue) {
            StreamingProviderView(provider: .rtlPlus)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 1100, height: 740)
        Window(StreamingProvider.magentaTV.name, id: StreamingProvider.magentaTV.rawValue) {
            StreamingProviderView(provider: .magentaTV)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 1100, height: 740)
    }
}

private struct MonitorView: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    @ObservedObject var recordings: RecordingLibrary
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var updater: UpdateChecker
    @Binding var settingsVisible: Bool
    @AppStorage("onlyBusy") private var onlyBusy = false
    @AppStorage("preferredColumns") private var columns = 0
    @AppStorage("showGuideLiveVideo") private var showGuideLiveVideo = true
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var tvDrawerLogosOnly = false
    private var focusedID: String? { monitor.focusedID }
    @StateObject private var gridResize = GridResizeState()
    @State private var choosingTVChannel = false
    @State private var mosaicSearch = ""
    @State private var compactToolbar = false
    @AppStorage("tvExternalChannelList") private var externalChannels = false
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @State private var workspaceRecordingCount = 0
    @State private var recordingSection: RecordingWorkspaceSection = .recordings
    @State private var recordingServerFilter: RecordingServerFilter = .all
    @State private var managementRefreshID = UUID()
    @StateObject private var playbackWindow = PlaybackWindow()
    private var videoAvailable: Bool { focusedID != nil || monitor.viewingMode == .recordings && recordingSection == .recordings && recordings.selected != nil && recordings.playbackRequested }
    private var videoOnly: Bool { playbackWindow.fullScreen && videoAvailable }
    private var channelDrawerContext: PlaybackWindow.ChannelDrawerContext? {
        guard monitor.viewingMode == .tv, externalChannels, !settingsVisible, !choosingTVChannel,
              let focusedID, monitor.tuners.contains(where: { $0.id == focusedID }) else { return nil }
        return .init(monitor: monitor, serverID: fleet.activeID, logosOnly: tvDrawerLogosOnly)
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
        groupedMosaic
            ? GridFit.canFitGroups(counts: groupCounts, width: size.width, height: size.height, columns: columns)
            : GridFit.canFit(count: visibleTiles.count, width: size.width, height: size.height, columns: columns)
    }

    var body: some View {
        Group {
            if videoOnly, monitor.viewingMode == .recordings {
                ZStack { Color.black; VideoSurface(playback: recordings.playback, onDoubleClick: playbackWindow.toggleFullScreen) }
                    .overlay(alignment: .bottom) {
                        if let item = recordings.selected {
                            FullScreenPlaybackOverlay(visibility: playbackWindow.controls, title: item.name, detail: item.channelname) {
                                RecordingTransportView(library: recordings, playback: recordings.playback, item: item,
                                                       fullScreen: true, onEditingChanged: { playbackWindow.controls.interact($0) })
                            }
                        }
                    }.ignoresSafeArea()
            } else if videoOnly, let focusedID, let tuner = monitor.tuners.first(where: { $0.id == focusedID }) {
                ZStack {
                    Color.black
                    VideoSurface(playback: monitor.player(for: focusedID), onDoubleClick: playbackWindow.toggleFullScreen)
                }.overlay(alignment: .bottom) {
                    FullScreenPlaybackOverlay(visibility: playbackWindow.controls,
                                              title: monitor.preview(for: tuner)?.title ?? tuner.input.shortName,
                                              detail: monitor.headerTuner(for: tuner).input.shortName,
                                              encrypted: monitor.connected && !monitor.paused && monitor.preview(for: tuner)?.encrypted == true,
                                              liveMonitor: monitor) {
                        HStack(spacing: 14) {
                            Button { monitor.switchFocusedChannel(direction: -1) } label: {
                                Image(systemName: "chevron.up").frame(width: 28, height: 28)
                            }.help(L10n.text("previousChannelHelp")).accessibilityLabel(L10n.text("previousChannel"))
                            Button { monitor.switchFocusedChannel(direction: 1) } label: {
                                Image(systemName: "chevron.down").frame(width: 28, height: 28)
                            }.help(L10n.text("nextChannelHelp")).accessibilityLabel(L10n.text("nextChannel"))
                            if monitor.viewingMode == .tv {
                                TVChannelGroupButton(monitor: monitor, serverID: fleet.activeID, playbackWindow: playbackWindow)
                            }
                            Spacer()
                            PlaybackTrackMenu(playback: monitor.player(for: tuner.id))
                            Button { monitor.toggleAudio(tuner.id) } label: {
                                Image(systemName: monitor.audioID == tuner.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                    .frame(width: 28, height: 28)
                            }.help(L10n.text(monitor.audioID == tuner.id ? "muteHelp" : "unmuteHelp"))
                                .accessibilityLabel(L10n.text("audioForChannel", monitor.preview(for: tuner)?.title ?? tuner.input.shortName))
                                .accessibilityValue(L10n.text(monitor.audioID == tuner.id ? "audioOn" : "audioMuted"))
                        }.buttonStyle(.plain).font(.title3)
                    }
                }.ignoresSafeArea()
            } else {
                monitorContent
            }
        }
        .background(PlaybackWindowBridge(controller: playbackWindow, focused: focusedID != nil,
                                         videoAvailable: videoAvailable,
                                         blocked: settingsVisible || choosingTVChannel,
                                         leaveZoom: { fleet.leaveZoom() },
                                         switchChannel: { monitor.switchFocusedChannel(direction: $0) },
                                         toggleMute: { fleet.toggleMute() }))
        .onGeometryChange(for: Bool.self) { $0.size.width < 920 } action: { compactToolbar = $0 }
        .toolbar { mainToolbar }
        .toolbarBackground(WorkspacePalette.chrome, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbar(videoOnly || compactToolbar ? .hidden : .visible, for: .windowToolbar)
        .environmentObject(playbackWindow)
        .onChange(of: channelDrawerContext, initial: true) { _, context in
            playbackWindow.setChannelDrawerContext(context)
        }
        .task(id: fleet.activeID + "/" + monitor.viewingMode.rawValue) {
            guard monitor.viewingMode == .recordings else { return }
            var ticks = 0
            while !Task.isCancelled {
                await recordings.updatePlayback()
                if ticks % 30 == 0 { await recordings.refresh(background: true) }
                ticks += 1
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    private var monitorContent: some View {
        let mode = monitor.viewingMode
        let contentInset: CGFloat = mode == .recordings ? 0 : mode == .mosaic ? 16 : 10
        return VStack(spacing: 0) {
            if compactToolbar {
                HStack(spacing: 6) {
                    modeTabs
                    Spacer(minLength: 4)
                    serverControls
                }
                .padding(.horizontal, 10)
                .frame(height: 38).background(WorkspacePalette.chrome)
                Divider()
            }
            if monitor.viewingMode == .mosaic {
                mosaicBar.padding(.horizontal, contentInset).padding(.vertical, 9)
                Divider()
            }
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

            Group {
                if monitor.viewingMode == .epg {
                    ProgrammeGuideView(monitor: monitor, refreshTrigger: monitor.guideRefreshID,
                                       guideServerID: fleet.activeID, compact: compactToolbar, liveStream: fleet.guideStream,
                                       hasLiveStream: fleet.guideTile != nil,
                                       playChannel: { fleet.playGuideChannel($0) },
                                       liveTile: (showGuideLiveVideo ? fleet.guideTile : nil).map { tile in
                        AnyView(GuideLivePreview(tuner: tile.tuner, monitor: tile.server.monitor,
                                                 playback: tile.server.monitor.player(for: tile.tuner.id),
                                                 stop: fleet.stopGuideStream, openTV: fleet.openGuideStreamInTV)
                            .id(tile.id))
                    }).id(fleet.activeID)
                } else {
                GeometryReader { geometry in
                Group {
                if monitor.viewingMode == .recordings {
                    RecordingsView(library: recordings, monitor: monitor, fleet: fleet,
                                   section: $recordingSection, serverFilter: $recordingServerFilter, totalCount: $workspaceRecordingCount,
                                   managementRefreshID: managementRefreshID)
                } else if monitor.viewingMode == .tv, let tuner = visible.first {
                    TVWorkspace(monitor: monitor, tuner: tuner, serverID: fleet.activeID,
                                externalChannels: externalChannels, choosingChannel: $choosingTVChannel,
                                togglePause: fleet.togglePause)
                        .id(fleet.activeID)
                } else if groupedMosaic && !visibleTiles.isEmpty {
                    let fit = GridFit.calculateGroups(counts: groupCounts, width: geometry.size.width, height: geometry.size.height, preferredColumns: columns)
                    ScrollView(.vertical) {
                        VStack(spacing: 8) {
                            ForEach(fleet.nodes) { node in
                                let tiles = visibleTiles.filter { $0.server.id == node.id }
                                VStack(spacing: 0) {
                                    serverSectionHeader(node)
                                    if !tiles.isEmpty {
                                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(fit.width), spacing: GridFit.gap), count: fit.columns), alignment: .center, spacing: GridFit.gap) {
                                            ForEach(tiles) { tile in
                                                TunerTile(tuner: tile.tuner, monitor: node.monitor,
                                                          playback: node.monitor.player(for: tile.tuner.id), focused: false, compact: fit.width < 185) {
                                                    fleet.focus(tile)
                                                }.frame(width: fit.width, height: max(90, fit.height))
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
                        let fit = GridFit.calculate(count: visibleTiles.count, width: geometry.size.width, height: geometry.size.height, preferredColumns: columns)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(fit.width), spacing: GridFit.gap), count: fit.columns), alignment: .center, spacing: GridFit.gap) {
                            ForEach(visibleTiles) { tile in
                                TunerTile(tuner: tile.tuner, monitor: tile.server.monitor,
                                          playback: tile.server.monitor.player(for: tile.tuner.id), focused: false,
                                          serverName: fleet.hasMultipleServers ? tile.server.profile.label : nil, compact: fit.width < 185) {
                                    fleet.focus(tile)
                                }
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
                        TunerTile(tuner: tuner, monitor: monitor, playback: monitor.player(for: tuner.id), focused: true) {
                            fleet.setMode(.mosaic)
                        }
                    ))
                } else {
                    let fit = GridFit.calculate(count: visible.count, width: geometry.size.width, height: geometry.size.height, preferredColumns: focusedID == nil ? columns : 1)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(fit.width), spacing: GridFit.gap), count: fit.columns), alignment: .center, spacing: GridFit.gap) {
                        ForEach(visible) { tuner in
                            TunerTile(tuner: tuner, monitor: monitor, playback: monitor.player(for: tuner.id), focused: focusedID == tuner.id, compact: focusedID != tuner.id && fit.width < 185) {
                                monitor.focus(tuner.id)
                            }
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
            .padding(.horizontal, contentInset)
            .padding(.top, mode == .recordings ? 6 : mode == .mosaic ? 8 : 10)
            .padding(.bottom, mode == .recordings ? 0 : mode == .tv ? 12 : 14)
            .overlayPreferenceValue(FocusedVideoBounds.self) { anchor in
                if monitor.viewingMode == .tv, externalChannels, let anchor {
                    GeometryReader { geometry in
                        let midpoint = geometry[anchor].midY
                        TVChannelGroupButton(monitor: monitor, serverID: fleet.activeID, playbackWindow: playbackWindow,
                                             side: .left, gutterWidth: contentInset)
                            .position(x: contentInset / 2, y: midpoint)
                        TVChannelGroupButton(monitor: monitor, serverID: fleet.activeID, playbackWindow: playbackWindow,
                                             side: .right, gutterWidth: contentInset)
                            .position(x: geometry.size.width - contentInset / 2, y: midpoint)
                    }
                }
            }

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
                    TunerStatusSummary(monitor: monitor, fleet: fleet)
                    Spacer()
                    StreamThroughputView(fleet: fleet)
                    if let update = monitor.lastUpdate {
                        Text("·")
                        Text(L10n.text("updatedAt", L10n.time(update, seconds: false, format: clockFormat)))
                    }
                }
            }
            .font(.system(size: 13)).lineLimit(1)
            .padding(.horizontal, 20).frame(height: 39)
            .background(WorkspacePalette.chrome)
        }
        .background(Color(nsColor: WorkspacePalette.canvas))
        .onChange(of: monitor.focusedID) { _, _ in choosingTVChannel = false }
        .onChange(of: gridResize.size) { _, size in
            if monitor.viewingMode == .mosaic && focusedID == nil && !visibleTiles.isEmpty && columns > 0 && !gridCanFit(columns: columns, size: size) {
                columns = 0
            }
        }
        .onChange(of: monitor.pollingSeconds) { _, seconds in fleet.setPollingSeconds(seconds) }
        .onChange(of: language.language) { _, _ in monitor.updateProgramme() }
    }

    @ToolbarContentBuilder private var mainToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                Text("Tunerfenster").font(.system(size: 17, weight: .bold)).foregroundStyle(Color(nsColor: WorkspacePalette.ink))
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                Divider().frame(height: 20).padding(.horizontal, 5)
                modeTabs
            }.fixedSize().padding(.leading, 12).padding(.vertical, 2)
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible, placement: .automatic)
        } else {
            ToolbarItem(placement: .automatic) { Spacer() }
        }
        ToolbarItem(placement: .primaryAction) {
            serverControls
        }
    }

    private var modeTabs: some View {
        ForEach(ViewingMode.allCases) { mode in
            WorkspaceTab(title: mode.title, symbol: compactToolbar ? nil : mode.symbol, selected: mode == monitor.viewingMode) {
                fleet.setMode(mode)
            }
        }
    }

    private var serverControls: some View {
        HStack(spacing: 8) {
            Circle().fill(monitor.connected ? Color(nsColor: WorkspacePalette.connected) : .orange).frame(width: 8, height: 8)
                .accessibilityLabel(L10n.text(monitor.connected ? "connected" : "disconnected"))
            Menu {
                ForEach(fleet.nodes) { node in
                    Button { fleet.activate(node.id) } label: {
                        if node.id == fleet.activeID { Label(node.profile.label, systemImage: "checkmark") }
                        else { Text(node.profile.label) }
                    }
                    .disabled(node.monitor.connection.address != node.profile.address || node.monitor.connection.username != node.profile.username)
                }
            } label: {
                Text(fleet.activeNode.profile.label).lineLimit(1).frame(maxWidth: compactToolbar ? 100 : nil)
            }.fixedSize().help(L10n.text("selectServerHelp"))
            Divider().frame(height: 18)
            Button { settingsVisible = true } label: { Image(systemName: "gearshape") }
                .help(L10n.text("settings")).accessibilityLabel(L10n.text("settings"))
            Menu {
                Button(L10n.text("fullScreen"), action: playbackWindow.toggleFullScreen)
                Button(L10n.text("refresh"), action: refreshWorkspace)
                Button(L10n.text("managementTitle")) { recordingSection = .planned; fleet.setMode(.recordings) }
                if monitor.canSelectFocusedTuner {
                    Picker(L10n.text("tvTuner"), selection: Binding(get: { focusedID ?? "" }, set: monitor.selectFocusedTuner)) {
                        ForEach(monitor.tuners) { Text(monitor.headerTuner(for: $0).input.shortName).tag($0.id) }
                    }
                }
                Divider()
                Picker(L10n.text("appearance"), selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                Picker(L10n.text("language"), selection: $language.language) {
                    ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                }
                PollingIntervalMenu(monitor: monitor) { settingsVisible = true }
            } label: { Image(systemName: "ellipsis") }
                .menuIndicator(.hidden).accessibilityLabel(L10n.text("moreActions"))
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

    private var mosaicBar: some View {
        HStack(spacing: 10) {
            if focusedID == nil {
                WorkspaceSearch(title: L10n.text("mosaicSearch"), text: $mosaicSearch)
                    .frame(minWidth: 120, maxWidth: 350)
                let busyCount = matchingTiles.filter(isBusy).count
                WorkspaceSegmentedPicker(title: L10n.text("allTuners"), values: [false, true], selection: $onlyBusy) { busy in
                    L10n.text(busy ? "busy" : "all") + " " + String(busy ? busyCount : matchingTiles.count)
                }.frame(minWidth: 146, idealWidth: 182, maxWidth: 196)
                Divider().frame(height: 26)
                WorkspaceMenu(title: columns == 0 ? L10n.text("autoFit") : L10n.text(columns == 1 ? "oneColumn" : "columnCount", String(columns)),
                              symbol: "square.grid.2x2") {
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
            ViewThatFits(in: .horizontal) {
                channelControls.fixedSize()
                channelControls.labelStyle(.iconOnly).fixedSize()
            }
            Button(action: fleet.togglePause) { Image(systemName: monitor.paused ? "play.fill" : "pause.fill") }
                .accessibilityLabel(L10n.text(monitor.paused ? "resume" : "pause")).help(L10n.text(monitor.paused ? "resumeHelp" : "pauseHelp"))
            Button(action: refreshWorkspace) { Image(systemName: "arrow.clockwise") }
                .disabled(monitor.paused).accessibilityLabel(L10n.text("refresh")).help(L10n.text("refresh"))
        }.controlSize(.large).buttonStyle(WorkspaceButtonStyle())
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
                    .help(L10n.text("previousChannelHelp")).accessibilityLabel(L10n.text("previousChannel"))
                    .disabled(!monitor.canSwitchFocusedChannel)
                Button { monitor.switchFocusedChannel(direction: 1) } label: { Image(systemName: "chevron.down") }
                    .help(L10n.text("nextChannelHelp")).accessibilityLabel(L10n.text("nextChannel"))
                    .disabled(!monitor.canSwitchFocusedChannel)
                Button { choosingTVChannel = true } label: { Label(L10n.text("chooseChannel"), systemImage: "list.bullet") }
                    .popover(isPresented: $choosingTVChannel, arrowEdge: .bottom) {
                        ChannelSelectionView(monitor: monitor, tuner: tuner) { choosingTVChannel = false }
                    }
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
            Button(L10n.text("settings")) { settingsVisible = true }
        }.padding(12).background(color.opacity(0.09)).padding(.horizontal, 14).padding(.bottom, 10)
    }

    private func placeholder(title: String, detail: String, symbol: String, loading: Bool) -> some View {
        VStack(spacing: 14) {
            if loading { ProgressView().controlSize(.large) }
            else { Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.secondary) }
            Text(title).font(.title2.weight(.medium))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 430)
            if monitor.tuners.isEmpty && !loading { Button(L10n.text("openSettings")) { settingsVisible = true } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TunerTile: View {
    @EnvironmentObject private var playbackWindow: PlaybackWindow
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var language = LanguageStore.shared
    let tuner: Tuner
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    let focused: Bool
    var serverName: String? = nil
    var compact = false
    let toggleFocus: () -> Void
    @State private var choosingChannel = false
    @State private var showingReception = false
    @State private var showingStatistics = false
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0

    private var preview: Preview? { monitor.preview(for: tuner) }
    private var headerTuner: Tuner { monitor.headerTuner(for: tuner) }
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
                Group {
                    if !focused, monitor.viewingMode == .mosaic, let number = headerTuner.input.tunerNumber {
                        ViewThatFits(in: .horizontal) {
                            Text(headerTuner.input.shortName).fixedSize(horizontal: true, vertical: false)
                            Text(number)
                        }
                    } else {
                        Text(headerTuner.input.shortName)
                    }
                }.font(.system(size: 13, weight: .semibold)).lineLimit(1)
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
            }.padding(.horizontal, compact ? 6 : 10).frame(height: compact ? 23 : 28)
            .popover(isPresented: $choosingChannel, arrowEdge: .bottom) {
                ChannelSelectionView(monitor: monitor, tuner: tuner) { choosingChannel = false }
            }
            .popover(isPresented: $showingReception, arrowEdge: .bottom) {
                ReceptionDetailsView(monitor: monitor, tuner: tuner)
            }

            ZStack {
                if stateKey == "idle" { Color(nsColor: WorkspacePalette.idle) } else { Color.black }
                if active {
                    VideoSurface(playback: playback, onDoubleClick: videoDoubleClick)
                    if !playback.isPlaying {
                        VStack(spacing: 7) {
                            if playback.status.contains("…") { ProgressView().controlSize(.small) }
                            Text(playback.status).font(.caption).foregroundStyle(.white).multilineTextAlignment(.center)
                        }
                        .padding(6)
                        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 5))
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
                        HStack {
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
                            Spacer(minLength: 4)
                            if focused { PlaybackTrackMenu(playback: playback, compact: true) }
                            Button { monitor.toggleAudio(tuner.id) } label: {
                                Image(systemName: monitor.audioID == tuner.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            }.buttonStyle(.plain).help(monitor.audioID == tuner.id ? L10n.text("muteHelp") : L10n.text("unmuteHelp"))
                                .accessibilityValue(L10n.text(monitor.audioID == tuner.id ? "audioOn" : "audioMuted"))
                                .accessibilityLabel(L10n.text("audioForChannel", preview?.title ?? tuner.input.shortName))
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
                    VStack(spacing: 6) {
                        Image(systemName: !monitor.connected ? "wifi.slash" : headerTuner.hasOwnPreview ? "play.rectangle" : headerTuner.hasEPG ? "list.bullet.rectangle" : "tv")
                            .font(.system(size: 22, weight: .light)).foregroundStyle(Color(white: 0.48))
                        Text(idleTitle).font(.system(size: 12)).foregroundStyle(Color(white: 0.7))
                        if headerTuner.hasEPG && !headerTuner.hasOwnPreview && monitor.connected && !monitor.paused {
                            Text(L10n.text("epgNoVideo")).font(.system(size: 10)).foregroundStyle(Color(white: 0.58))
                        }
                    }.padding(8).multilineTextAlignment(.center)
                        .onTapGesture(count: 2, perform: videoDoubleClick)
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
                .padding(.horizontal, compact ? 6 : 10).frame(height: compact ? 18 : 24)
                .help(receptionHelp)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(receptionHelp)
            }
        }
        .background(Color(nsColor: WorkspacePalette.panel))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: !focused && monitor.audioID == tuner.id ? WorkspacePalette.blue : WorkspacePalette.border), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(headerTuner.input.shortName), \(state), \(preview?.title ?? "")")
    }

    private func videoDoubleClick() {
        if focused { playbackWindow.toggleFullScreen() }
        else { toggleFocus() }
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

private struct ConnectionView: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage("showGuideLiveVideo") private var showGuideLiveVideo = true
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var tvDrawerLogosOnly = false
    @AppStorage(ChannelDisplayPreferences.guideLogosOnly) private var guideLogosOnly = false
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var updater: UpdateChecker
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Connection
    @State private var serverName: String
    @State private var selectedServer: String?
    @State private var loadingCredentials = false
    @State private var confirmRemoval = false
    @State private var error: AppError?
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0
    @AppStorage("tvExternalChannelList") private var externalChannels = false
    private var monitor: Monitor { fleet.active }

    init(fleet: ServerFleet, updater: UpdateChecker) {
        self.fleet = fleet
        self.updater = updater
        _draft = State(initialValue: fleet.active.connection)
        _serverName = State(initialValue: fleet.activeNode.profile.name)
        _selectedServer = State(initialValue: fleet.activeID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(L10n.text("settings")).font(.title2.weight(.semibold))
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
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L10n.text("externalChannels"), isOn: $externalChannels)
                Toggle(L10n.text("tvDrawerLogosOnly"), isOn: $tvDrawerLogosOnly)
                Toggle(L10n.text("guideLogosOnly"), isOn: $guideLogosOnly)
                Toggle(L10n.text("showGuideLiveVideo"), isOn: $showGuideLiveVideo)
            }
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
            }.textFieldStyle(.roundedBorder).disabled(!fleet.ready)
            Text(L10n.text("credentialsNote"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(L10n.text("bandSwitchMHz"))
                TextField("11700", value: $switchMHz, format: .number.grouping(.never).precision(.fractionLength(0...3)))
                    .textFieldStyle(.roundedBorder).frame(width: 100)
                    .onChange(of: switchMHz) { _, value in
                        if !value.isFinite || value < 1000 || value > 100000 { switchMHz = 11700 }
                    }
            }
            Text(L10n.text("bandSwitchNote")).font(.caption).foregroundStyle(.secondary)
            Divider()
            PollingSettingsView(monitor: monitor)
            Divider()
            CommercialSettingsView()
            Divider()
            UpdateSettingsView(updater: updater)
            if let error { Text(error.localizedDescription).font(.callout).foregroundStyle(ThemeColors.warning) }
            HStack {
                Spacer()
                Button(L10n.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("connect")) {
                    do { try fleet.save(id: selectedServer, name: serverName, connection: draft); dismiss() }
                    catch { self.error = .wrapping(error) }
                }.keyboardShortcut(.defaultAction).disabled(draft.baseURL == nil || loadingCredentials || !fleet.ready)
            }
        }.padding(26).frame(width: 470)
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

    private func addServer() {
        selectedServer = nil
        serverName = ""
        draft = Connection(address: "", username: "", password: "")
        loadingCredentials = false
        error = nil
    }

    private func selectServer(_ id: String) {
        guard let node = fleet.nodes.first(where: { $0.id == id }) else { return }
        selectedServer = id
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

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
