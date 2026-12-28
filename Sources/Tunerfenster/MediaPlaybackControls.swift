import Combine
import MediaPlayer

@MainActor
final class MediaPlaybackControls {
    struct Source: Equatable {
        let target: PlayerTransportTarget
        let title: String
    }

    private var mainSource: Source?
    private var windowSource: Source?
    private var source: Source?
    private var changes: AnyCancellable?
    private var handlers = [(MPRemoteCommand, Any)]()

    private struct State: Equatable {
        let title: String
        let live: Bool
        let paused: Bool
        let canSkip: Bool
    }
    private var published: State?

    func follow(_ source: Source?) {
        mainSource = source
        updateSource(windowSource ?? source)
    }

    func focusTVWindow(_ source: Source?) {
        windowSource = source
        updateSource(source ?? mainSource)
    }

    private func updateSource(_ source: Source?) {
        guard self.source != source else { return }
        changes = nil
        self.source = source
        if let source {
            var updates = source.target.player.objectWillChange.eraseToAnyPublisher()
            if case .recording(let library) = source.target {
                updates = updates.merge(with: library.objectWillChange).eraseToAnyPublisher()
            }
            // Read the settled values after the player's group of @Published updates.
            changes = updates.receive(on: DispatchQueue.main)
                .throttle(for: .milliseconds(50), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] in self?.refresh() }
        }
        refresh()
    }

    private var state: State? {
        guard let source, source.target.acceptsCommands else { return nil }
        let player = source.target.player
        let live: Bool, paused: Bool
        switch source.target {
        case .recording:
            live = false
            paused = player.isPaused
        case .timeshift:
            live = true
            paused = player.timeshiftPausedAt != nil
        }
        guard !player.ended, !player.failed, paused || player.isRenderingMedia || player.seekingTimeshift else { return nil }
        return State(title: source.title, live: live, paused: paused, canSkip: source.target.canSkip)
    }

    private func refresh() {
        let current = state
        guard current != published else { return }
        let previous = published
        published = current
        let info = MPNowPlayingInfoCenter.default()
        guard let current else {
            for (command, token) in handlers {
                command.removeTarget(token)
                command.isEnabled = false
            }
            handlers.removeAll()
            info.playbackState = .stopped
            info.nowPlayingInfo = nil
            return
        }

        let center = MPRemoteCommandCenter.shared()
        if handlers.isEmpty {
            register(center.playCommand, .setPaused(false))
            register(center.pauseCommand, .setPaused(true))
            register(center.togglePlayPauseCommand, .togglePause)
            center.skipBackwardCommand.preferredIntervals = [10]
            center.skipForwardCommand.preferredIntervals = [10]
            register(center.skipBackwardCommand, .skip(-10))
            register(center.skipForwardCommand, .skip(10))
            register(center.previousTrackCommand, .skip(-10))
            register(center.nextTrackCommand, .skip(10))
        }
        for command in [center.skipBackwardCommand, center.skipForwardCommand, center.previousTrackCommand, center.nextTrackCommand] {
            command.isEnabled = current.canSkip
        }
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: current.title,
            MPNowPlayingInfoPropertyIsLiveStream: current.live,
            MPNowPlayingInfoPropertyPlaybackRate: current.paused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue
        ]
        if previous?.paused != current.paused {
            info.playbackState = current.paused ? .paused : .playing
        }
    }

    private func register(_ command: MPRemoteCommand, _ action: PlayerCommand) {
        let handler: @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { [weak self] _ in
            guard let self else { return .noActionableNowPlayingItem }
            if Thread.isMainThread { return MainActor.assumeIsolated { self.perform(action) } }
            return DispatchQueue.main.sync { self.perform(action) }
        }
        handlers.append((command, command.addTarget(handler: handler)))
        command.isEnabled = true
    }

    private func perform(_ action: PlayerCommand) -> MPRemoteCommandHandlerStatus {
        guard state != nil, let source else { return .noActionableNowPlayingItem }
        guard source.target.handle(action) else { return .commandFailed }
        refresh()
        return .success
    }
}
