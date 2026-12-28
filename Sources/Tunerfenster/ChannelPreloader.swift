import Foundation

/// One silent candidate for the main TV window. It has no history callback
/// and never participates in the visible tuner selection until it is adopted.
@MainActor
final class ChannelPreloader {
    static let preferenceKey = "preloadNextChannel"

    struct Key: Equatable {
        let tuner: String
        let path: String
        let mode: TimeshiftMode
    }

    private(set) var key: Key?
    var changed: (() -> Void)?
    private(set) var player: Playback? { didSet { if player !== oldValue { changed?() } } }
    var ready: Bool {
        guard let key else { return false }
        return player?.isPlayingLiveStream(key: key.path, mode: key.mode) == true
    }
    private var task: Task<Void, Never>?

    func prepare(_ next: Key, preferences: UserDefaults, delay: Duration = .milliseconds(700),
                 start: @escaping @MainActor (Playback) async throws -> Void) {
        guard key != next else { return }
        cancel()
        key = next
        task = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.key == next, !Task.isCancelled else { return }
            let candidate = Playback(preferences: preferences)
            candidate.setMuted(true)
            player = candidate
            do {
                try await start(candidate)
                // Never retry a failed speculative stream on every status poll.
                for _ in 0..<40 {
                    guard !Task.isCancelled, player === candidate else { return }
                    if candidate.isPlayingLiveStream(key: next.path, mode: next.mode) { return }
                    try await Task.sleep(for: .milliseconds(250))
                }
            } catch { /* The foreground player handles ordinary tuning errors. */ }
            guard player === candidate else { return }
            candidate.stop()
            player = nil
        }
    }

    func take(_ requested: Key) -> Playback? {
        guard key == requested, let player,
              player.isPlayingLiveStream(key: requested.path, mode: requested.mode) else {
            cancel()
            return nil
        }
        self.player = nil
        cancel()
        return player
    }

    func cancel() {
        task?.cancel()
        task = nil
        key = nil
        player?.stop()
        player = nil
    }
}
