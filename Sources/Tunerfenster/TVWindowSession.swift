import AppKit
import Combine

/// Only the catalogue and server connection belong to the monitor. A TV window
/// never changes its server's viewing mode, tuner selection or main player.
@MainActor
final class TVWindowSession: ObservableObject, Identifiable {
    struct Selection: Equatable {
        let preview: Preview
        let channelID: String?

        init(_ preview: Preview, channel: Channel?) {
            self.preview = preview
            channelID = channel?.uuid
        }

        @MainActor static func resolve(_ channel: Channel, on monitor: Monitor) -> Self? {
            guard let (_, choice) = ChannelPlayback.target(channel: channel, tuners: monitor.tuners,
                                                          choices: monitor.choices, preferredID: nil) else { return nil }
            return Self(choice.preview, channel: channel)
        }
    }

    let id = UUID()
    let monitor: Monitor
    let player: Playback
    let numbers = ChannelNumberEntry()
    @Published private(set) var selection: Selection?
    @Published private(set) var previous: Selection?
    @Published private(set) var muted = true
    @Published private(set) var volume = 100
    @Published private(set) var failure: AppError?
    @Published private(set) var schedule: ProgrammeSchedule?
    @Published var choosing = false
    @Published private(set) var mini = false
    private var regularFrame: NSRect?

    func toggleMini() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        mini.toggle()
        window.level = mini ? .floating : .normal
        window.titlebarAppearsTransparent = mini
        window.titleVisibility = mini ? .hidden : .visible
        window.contentMinSize = mini ? NSSize(width: 240, height: 135) : NSSize(width: 440, height: 300)
        if mini {
            regularFrame = window.frame
            window.setContentSize(NSSize(width: 360, height: 203))
        } else if let regularFrame {
            window.setFrame(regularFrame, display: true)
        }
    }
    private(set) var tileID: String?
    private var streamTask: Task<Void, Never>?
    private var scheduleTask: Task<Void, Never>?
    private var changes: AnyCancellable?
    weak var window: NSWindow?

    init(monitor: Monitor, selection: Selection?, tileID: String? = nil) {
        group = monitor.tvGroup
        self.monitor = monitor
        self.selection = selection
        self.tileID = tileID
        player = Playback()
        player.setVolume(volume)
    }

    var title: String { selection?.preview.title ?? L10n.text("newTVWindow") }
    @Published var showGuide = false
    @Published var group: String
    var rows: [TVChannelRow] { monitor.tvChannelRows(group: group) }

    func start() {
        if !group.isEmpty && rows.isEmpty { group = "" }
        if let tileID, let selection { monitor.setDetached(selection.preview.path, for: tileID) }
        changes = Publishers.CombineLatest(monitor.$connected.removeDuplicates(), monitor.$timeshiftMode.removeDuplicates())
            .dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.refresh()
            }
        refresh()
    }

    func close() {
        changes?.cancel()
        changes = nil
        numbers.cancel()
        cancelStream()
        releaseTile()
    }

    func releaseTile() {
        if let tileID {
            monitor.setDetached(nil, for: tileID)
            self.tileID = nil
        }
    }

    func select(_ channel: Channel) {
        guard let next = Selection.resolve(channel, on: monitor) else { return }
        select(next)
    }

    func select(_ next: Selection) {
        choosing = false
        guard next != selection else { return }
        releaseTile()
        previous = selection
        selection = next
        monitor.tvWindows?.selectionChanged(self)
        refresh()
    }

    func stopViewing() {
        releaseTile()
        group = ""
        previous = selection
        selection = nil
        cancelStream()
        monitor.tvWindows?.selectionChanged(self)
    }

    func goBack() {
        if let previous { select(previous) }
    }

    func step(_ direction: Int) {
        if let channel = rows.adjacentChannel(selection?.channelID, direction) { select(channel) }
    }

    func setMuted(_ value: Bool) {
        if !value {
            if volume == 0 { setVolume(50) }
            monitor.tvWindows?.takeAudio(self)
        }
        muted = value
        player.setMuted(value)
    }

    func setVolume(_ value: Int) {
        volume = min(100, max(0, value))
        player.setVolume(volume)
        if volume == 0 { setMuted(true) }
    }

    private func cancelStream() {
        streamTask?.cancel()
        scheduleTask?.cancel()
        streamTask = nil
        scheduleTask = nil
        player.stop()
        schedule = nil
        failure = nil
    }

    func refresh() {
        cancelStream()
        guard let selection, monitor.connected, let api = monitor.programmeAPI else { return }
        let mode = monitor.liveTimeshiftMode
        let channel = monitor.channels.first { $0.uuid == selection.channelID && $0.enabled != false }
        let preview: Preview
        if let channel, let resolved = Selection.resolve(channel, on: monitor) {
            // A switch between LAN and remote access can change a service into a channel URL.
            preview = monitor.choices.contains(where: { $0.preview.path == selection.preview.path && $0.plays(channel) })
                ? selection.preview : resolved.preview
        } else if selection.channelID == nil, !monitor.connection.isRemote {
            preview = selection.preview
        } else {
            failure = .message("reminderChannelUnavailable")
            return
        }
        if let channel { loadSchedule(api, channelID: channel.uuid) }
        streamTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, monitor.programmeAPI === api, monitor.connected else { return }
                do {
                    if !player.isPlayingLiveStream(key: preview.path, mode: mode) {
                        try await monitor.prepareLivePlayer(player, api: api, preview: preview, channel: channel, mode: mode) {
                            self.monitor.connected && self.monitor.liveTimeshiftMode == mode && self.selection == selection
                        }
                    }
                    guard !Task.isCancelled else { return }
                    if failure != nil { failure = nil }
                    player.updateStatus(reportedFailure: player.isPlaying ? nil : monitor.tuningFailure(for: preview))
                } catch {
                    guard !Task.isCancelled else { return }
                    failure = .wrapping(error)
                }
                do { try await Task.sleep(for: .seconds(failure == nil ? 1 : 5)) } catch { return }
            }
        }
    }

    private func loadSchedule(_ api: API, channelID: String) {
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                if let incoming = try? await api.programmeSchedule(channelID: channelID, language: L10n.language) {
                    guard let self, !Task.isCancelled else { return }
                    let now = Date().timeIntervalSince1970
                    let oldest = player.timeshiftRange.map { now + $0.lowerBound - ProcessInfo.processInfo.systemUptime } ?? now
                    let ids = Set(incoming.events.map(\.id))
                    let past = schedule?.events.filter { $0.stop >= oldest && $0.stop <= now && !ids.contains($0.id) } ?? []
                    schedule = ProgrammeSchedule(events: past + incoming.events, channelID: channelID)
                }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard !choosing, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        if showGuide {
            guard event.keyCode == 53 else { return false }
            if !event.isARepeat { showGuide = false }
            return true
        }
        if player.teletext != nil, let input = TeletextInput(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) {
            if !event.isARepeat {
                switch input {
                case .close: player.closeTeletext()
                case .digit(let digit): player.teletextDigit(digit)
                }
            }
            return true
        }
        if numbers.handleChannel(event, select: { [weak self] number in
            guard let self else { return nil }
            let match = ChannelNumberMatch.find(number, in: rows.map(\.channel)) { _ in true }
            if case .channel(let channel) = match { select(channel) }
            return match
        }) { return true }
        if let command = PlayerCommand(event) {
            return PlayerTransportTarget.timeshift(player).handle(command, repeated: event.isARepeat)
        }
        if let direction = ChannelKeys.direction(event.keyCode) {
            if !event.isARepeat { step(direction) }
        } else {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "m": if !event.isARepeat { setMuted(!muted) }
            case "0": if !event.isARepeat { goBack() }
            default: return false
            }
        }
        return true
    }
}
