import Combine
import SwiftUI

struct PlaybackMenuState: Equatable {
    let pauseTitle: String
    let canPause: Bool
    let hasPreviousChannel: Bool
    let canFollowAll: Bool

    @MainActor init(monitor: Monitor) {
        let activeTV = monitor.viewingMode == .tv && !monitor.paused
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
    @StateObject private var state: AppMenuState
    @ObservedObject private var language = LanguageStore.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    private var monitor: Monitor { fleet.active }

    @MainActor init(fleet: ServerFleet, updater: UpdateChecker, showSearch: @escaping () -> Void) {
        self.fleet = fleet
        self.updater = updater
        self.showSearch = showSearch
        _state = StateObject(wrappedValue: AppMenuState(fleet: fleet, updater: updater))
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .textEditing) {
            WorkspaceSearchCommand()
            Button(L10n.text("globalSearchTitle"), action: showSearch).keyboardShortcut("k")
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
            Button(L10n.text(state.playback.pauseTitle)) {
                if monitor.viewingMode == .recordings { monitor.recordings.togglePause() } else { fleet.togglePause() }
            }.keyboardShortcut("p")
                .disabled(!state.playback.canPause)
            Button(L10n.text("lastWatchedChannel")) { monitor.playPreviousChannel() }
                .disabled(!state.playback.hasPreviousChannel)
            Button(L10n.text("refresh")) { Task {
                if monitor.viewingMode == .epg { monitor.guideRefreshID = UUID() }
                else if monitor.viewingMode == .recordings { await monitor.recordings.refresh() }
                else { fleet.refreshAll() }
            } }.keyboardShortcut("r")
            Divider()
            Button(L10n.text("followAll")) { monitor.followAll() }.disabled(!state.playback.canFollowAll)
        }
        CommandMenu(L10n.text("viewingMode")) {
            Button(L10n.text("mosaicMode")) { fleet.setMode(.mosaic) }.keyboardShortcut("1")
            Button(L10n.text("tvMode")) { fleet.setMode(.tv) }.keyboardShortcut("2")
            Button(L10n.text("epgMode")) { fleet.setMode(.epg) }.keyboardShortcut("3")
            Button(L10n.text("recordingsMode")) { fleet.setMode(.recordings) }.keyboardShortcut("4")
        }
        CommandMenu(L10n.text("language")) {
            Picker(L10n.text("language"), selection: $language.language) {
                ForEach(AppLanguage.allCases) { option in LanguageOption(language: option).tag(option) }
            }
        }
    }
}
