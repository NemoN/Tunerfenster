import AppKit

enum ChannelKeys {
    static let reversedKey = "reverseChannelKeys"

    static func direction(_ keyCode: UInt16, defaults: UserDefaults = .standard) -> Int? {
        guard keyCode == 125 || keyCode == 126 else { return nil }
        let next = defaults.bool(forKey: reversedKey) ? 126 : 125
        return keyCode == next ? 1 : -1
    }
}

enum PlayerCommand: Equatable {
    case togglePause
    case setPaused(Bool)
    case skip(TimeInterval)

    init?(_ event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return nil }
        switch event.keyCode {
        case 49: self = .togglePause
        case 123: self = .skip(-10)
        case 124: self = .skip(10)
        default: return nil
        }
    }
}

@MainActor
enum PlayerTransportTarget: Equatable {
    case recording(RecordingLibrary)
    case timeshift(Playback)

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.recording(a), .recording(b)): return a === b
        case let (.timeshift(a), .timeshift(b)): return a === b
        default: return false
        }
    }

    var player: Playback {
        switch self {
        case .recording(let library): return library.playback
        case .timeshift(let player): return player
        }
    }

    var acceptsCommands: Bool {
        switch self {
        case .recording(let library):
            return library.playbackRequested && !library.opening && library.playbackError == nil &&
                !library.playback.ended && !library.playback.failed
        case .timeshift(let player):
            return player.teletext == nil && player.canPauseTimeshift
        }
    }

    var canSkip: Bool {
        switch self {
        case .recording(let library): return library.playback.canSeek
        case .timeshift(let player): return player.timeshiftRange != nil
        }
    }

    func handle(_ key: PlayerCommand, repeated: Bool = false) -> Bool {
        guard acceptsCommands else { return false }
        if case .skip = key, !canSkip { return false }
        if repeated { return true }
        switch self {
        case .recording(let library):
            let player = library.playback
            switch key {
            case .togglePause:
                library.togglePause()
            case .setPaused(let paused):
                if player.isPaused != paused { library.togglePause() }
            case .skip(let seconds):
                let target = min(player.durationSeconds, max(0, player.positionSeconds + seconds))
                library.seekPlayback(to: target)
                library.savePlaybackPosition()
            }
        case .timeshift(let player):
            switch key {
            case .togglePause:
                player.toggleTimeshiftPauseWhenReady()
            case .setPaused(let paused):
                if player.timeshiftWantsPause != paused { player.toggleTimeshiftPauseWhenReady() }
            case .skip(let seconds):
                player.skipTimeshift(by: seconds)
            }
        }
        return true
    }
}
