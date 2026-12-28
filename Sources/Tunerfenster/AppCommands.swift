import Combine
import SwiftUI

struct PlaybackMenuState: Equatable {
    let pauseTitle: String
    let canPause: Bool
    let hasPreviousChannel: Bool
    let canFollowAll: Bool
    let canOpenMiniPlayer: Bool
    let canReturnToLive: Bool

    @MainActor init(monitor: Monitor) {
        let activeTV = monitor.viewingMode == .tv && !monitor.paused
        canOpenMiniPlayer = activeTV && monitor.connected && monitor.liveCount > 0
        canReturnToLive = (canOpenMiniPlayer && monitor.liveTimeshiftMode != .off) ||
            (monitor.viewingMode == .recordings && monitor.connected && monitor.recordings.liveChannel != nil)
        if monitor.viewingMode == .recordings || activeTV {
            pauseTitle = "recordingTogglePause"
        } else {
            pauseTitle = monitor.paused ? "resume" : "pauseAll"
        }
        canPause = monitor.viewingMode != .epg && !(activeTV && monitor.timeshiftMode == .off)
        hasPreviousChannel = monitor.previousChannel != nil
        canFollowAll = !monitor.savedManual.isEmpty
    }
}

@MainActor
final class AppMenuState: ObservableObject {
    @Published private(set) var playback: PlaybackMenuState
    @Published private(set) var isChecking: Bool
    private var subscriptions = Set<AnyCancellable>()
    private var updatePending = false

    init(fleet: ServerFleet, updater: UpdateChecker) {
        playback = PlaybackMenuState(monitor: fleet.active)
        isChecking = updater.isChecking
        fleet.objectWillChange.sink { [weak self] in
            guard let self, !self.updatePending else { return }
            self.updatePending = true
            // objectWillChange precedes the mutation. Read the final active server
            // and its commands after the current batch of status changes.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.updatePending = false
                let next = PlaybackMenuState(monitor: fleet.active)
                if self.playback != next { self.playback = next }
            }
        }.store(in: &subscriptions)
        updater.$isChecking.removeDuplicates().dropFirst().sink { [weak self] value in
            self?.isChecking = value
        }.store(in: &subscriptions)
    }
}

struct TunerfensterCommands: Commands {
    let fleet: ServerFleet
    let updater: UpdateChecker
    let showSearch: () -> Void
    @ObservedObject private var tvWindows: TVWindows
    @ObservedObject private var playbackWindow: PlaybackWindow
    @StateObject private var state: AppMenuState
    @ObservedObject private var language = LanguageStore.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    private var monitor: Monitor { fleet.active }

    @MainActor init(fleet: ServerFleet, updater: UpdateChecker, playbackWindow: PlaybackWindow, showSearch: @escaping () -> Void) {
        self.fleet = fleet
        self.updater = updater
        self.showSearch = showSearch
        self.tvWindows = fleet.tvWindows
        self.playbackWindow = playbackWindow
        _state = StateObject(wrappedValue: AppMenuState(fleet: fleet, updater: updater))
    }

    @AppStorage("customShortcuts") private var shortcuts = Data()
    @AppStorage("workspaceZoom") private var zoom = 100
    @AppStorage(ChannelKeys.reversedKey) private var reversedKeys = false

    private var target: PlayerTransportTarget? {
        if let session = tvWindows.focused { return .timeshift(session.player) }
        if let panel = playbackWindow.miniPlayer { return .timeshift(panel.playback) }
        if monitor.viewingMode == .recordings { return .recording(monitor.recordings) }
        return monitor.focusedID.map { .timeshift(monitor.player(for: $0)) }
    }

    private func step(_ direction: Int) {
        if let session = tvWindows.focused { session.step(direction) }
        else { monitor.switchFocusedChannel(direction: direction) }
    }

    @ViewBuilder private var transportButtons: some View {
        Button(L10n.text(reversedKeys ? "nextChannel" : "previousChannel")) { step(ChannelKeys.direction(126) ?? -1) }.keyboardShortcut(.upArrow)
            .disabled(tvWindows.focused == nil && !monitor.canSwitchFocusedChannel)
        Button(L10n.text(!reversedKeys ? "nextChannel" : "previousChannel")) { step(ChannelKeys.direction(125) ?? 1) }.keyboardShortcut(.downArrow)
            .disabled(tvWindows.focused == nil && !monitor.canSwitchFocusedChannel)
        Button(L10n.text("jumpBack10")) { _ = target?.handle(.skip(-10)) }.keyboardShortcut(.leftArrow)
        Button(L10n.text("jumpAhead10")) { _ = target?.handle(.skip(10)) }.keyboardShortcut(.rightArrow)
        Button(L10n.text("toggleSound")) {
            if let session = tvWindows.focused { session.setMuted(!session.muted) }
            else { monitor.toggleMute() }
        }.keyboardShortcut("m", modifiers: [.command, .option])
        Button(L10n.text("stopViewing")) {
            if let session = tvWindows.focused { session.stopViewing() }
            else if monitor.viewingMode == .recordings { monitor.recordings.stopPlayback() }
            else if monitor.viewingMode == .tv && !monitor.paused {
                playbackWindow.closeMenuMiniPlayer()
                monitor.togglePause()
            }
        }.keyboardShortcut(".")
        .disabled(tvWindows.focused == nil && ![ViewingMode.tv, .recordings].contains(monitor.viewingMode))
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L10n.text("newTVWindow")) { tvWindows.newWindow() }.keyboardShortcut(AppShortcut.newWindow.shortcut(shortcuts))
        }
        CommandGroup(after: .textEditing) {
            if let session = tvWindows.focused, session.selection != nil {
                Button(L10n.text("channelList")) { session.choosing = true }.keyboardShortcut("f")
            } else {
                WorkspaceSearchCommand()
            }
            Button(L10n.text("globalSearchTitle"), action: showSearch).keyboardShortcut(AppShortcut.search.shortcut(shortcuts))
        }
        CommandGroup(replacing: .appInfo) {
            Button(L10n.text("menuAbout")) { openWindow(id: "about") }
        }
        CommandGroup(replacing: .help) {
            Button(L10n.text("menuAppHelp")) { openURL(AppInfo.repositoryURL) }
                .keyboardShortcut("?", modifiers: .command)
        }
        CommandGroup(after: .appInfo) {
            Button(L10n.text("checkForUpdates")) {
                openWindow(id: "updates")
                Task { await updater.check() }
            }.disabled(state.isChecking)
        }
        CommandMenu(L10n.text("playbackMenu")) {
            Button(L10n.text(tvWindows.focused == nil ? state.playback.pauseTitle : "recordingTogglePause")) {
                if let session = tvWindows.focused { session.player.toggleTimeshiftPauseWhenReady(); return }
                if monitor.viewingMode == .recordings { monitor.recordings.togglePause() } else { fleet.togglePause() }
            }.keyboardShortcut(AppShortcut.pause.shortcut(shortcuts))
                .disabled(tvWindows.focused.map { $0.selection == nil || $0.monitor.liveTimeshiftMode == .off } ?? !state.playback.canPause)
            Button(L10n.text(tvWindows.focused.map { $0.mini ? "miniToWindow" : "miniPlayerOpen" } ??
                             (playbackWindow.miniPlayer == nil ? "miniPlayerOpen" : "miniPlayerReturn"))) {
                if let session = tvWindows.focused { session.toggleMini(); return }
                if let panel = playbackWindow.miniPlayer { panel.performClose(nil) }
                else { Task { @MainActor in _ = playbackWindow.openMenuMiniPlayer(on: monitor) } }
            }.keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(tvWindows.focused.map { $0.selection == nil } ?? (playbackWindow.miniPlayer == nil && !state.playback.canOpenMiniPlayer))
            Button(L10n.text("timeshiftLive")) {
                if case .recording(let library) = target { library.returnToLive(); return }
                let player = tvWindows.focused?.player ?? playbackWindow.miniPlayer?.playback ??
                    monitor.focusedID.map { monitor.player(for: $0) }
                if let player, player.canPauseTimeshift, !player.watchingLive { player.returnToLive() }
            }.keyboardShortcut(AppShortcut.live.shortcut(shortcuts))
                .disabled(tvWindows.focused.map { $0.selection == nil || $0.monitor.liveTimeshiftMode == .off }
                          ?? (playbackWindow.miniPlayer == nil && !state.playback.canReturnToLive))
            transportButtons
            Button(L10n.text("lastWatchedChannel")) {
                if let session = tvWindows.focused { session.goBack() }
                else { monitor.playPreviousChannel() }
            }.disabled(tvWindows.focused.map { $0.previous == nil } ?? !state.playback.hasPreviousChannel)
            Button(L10n.text("refresh")) { Task {
                if let session = tvWindows.focused { session.refresh(); return }
                if monitor.viewingMode == .epg { monitor.guideRefreshID = UUID() }
                else if monitor.viewingMode == .recordings { await monitor.recordings.refresh() }
                else { fleet.refreshAll() }
            } }.keyboardShortcut(AppShortcut.refresh.shortcut(shortcuts))
            Divider()
            Button(L10n.text("followAll")) { monitor.followAll() }.disabled(!state.playback.canFollowAll)
        }
        CommandMenu(L10n.text("viewingMode")) {
            Button(L10n.text("receptionHistory")) { openWindow(id: "receptionHistory") }
            Divider()
            Button(L10n.text("mosaicMode")) { fleet.setMode(.mosaic) }.keyboardShortcut(AppShortcut.mosaic.shortcut(shortcuts))
            Button(L10n.text("tvMode")) { fleet.setMode(.tv) }.keyboardShortcut(AppShortcut.tv.shortcut(shortcuts))
            Button(L10n.text("epgMode")) { fleet.setMode(.epg) }.keyboardShortcut(AppShortcut.epg.shortcut(shortcuts))
            Button(L10n.text("recordingsMode")) { fleet.setMode(.recordings) }.keyboardShortcut(AppShortcut.recordings.shortcut(shortcuts))
        }
        CommandGroup(after: .toolbar) {
            Button(L10n.text("videoFit")) { Task { await target?.player.fitVideoWindow() } }
                .keyboardShortcut("a", modifiers: [.option, .command])
            Button(L10n.text("toggleInfo")) {
                if let session = tvWindows.focused { session.showGuide.toggle() }
                else { NotificationCenter.default.post(name: .toggleTVInspector, object: nil) }
            }.keyboardShortcut("i", modifiers: [.option, .command])
            Divider()
            Button(L10n.text("zoomMore")) { zoom = min(135, zoom + 5) }.keyboardShortcut("+")
            Button(L10n.text("zoomLess")) { zoom = max(80, zoom - 5) }.keyboardShortcut("-")
            Button(L10n.text("zoomNormal")) { zoom = 100 }.keyboardShortcut("0")
        }
        CommandMenu(L10n.text("language")) {
            Picker(L10n.text("language"), selection: $language.language) {
                ForEach(AppLanguage.allCases) { option in LanguageOption(language: option).tag(option) }
            }.pickerStyle(.inline)
        }
    }
}
