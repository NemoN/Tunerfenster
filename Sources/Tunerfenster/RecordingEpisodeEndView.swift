import SwiftUI

struct RecordingEpisodeEndView: View {
    static let autoplayKey = "recordingSeriesAutoplay"
    @ObservedObject var library: RecordingLibrary
    @ObservedObject var playback: Playback
    @AppStorage(Self.autoplayKey) private var autoplay = false
    @AppStorage(RecordingGrouping.preferenceKey) private var grouping = RecordingGrouping.folders
    @AppStorage(RecordingSort.preferenceKey) private var sort = RecordingSort.dateNewest
    @State private var seconds = 5

    var body: some View {
        if playback.ended, let next = library.nextEpisodeAtEnd(sort: sort) {
            let session = library.playRequest
            let automatic = autoplay && grouping == .series && library.cancelledEpisodePlayback != session
            VStack(spacing: 8) {
                let name = RecordingEpisodeNumber(next.episode_disp).map { $0.label + " · " + next.name } ?? next.name
                Text(name).font(.headline).lineLimit(2)
                Button(L10n.text("libraryNextEpisode")) {
                    library.playNextEpisode(next.id, after: session, sort: sort)
                }
                if automatic {
                    HStack {
                        Text(L10n.text("libraryNextCountdown", String(seconds))).monospacedDigit()
                        Button(L10n.text("cancel")) { library.cancelNextEpisode() }
                    }.font(.callout)
                }
            }
            .padding(12)
            .foregroundStyle(.white)
            .background { VideoBackdrop().clipShape(RoundedRectangle(cornerRadius: 8)) }
            .environment(\.colorScheme, .dark)
            .task(id: Countdown(session: session, nextID: next.id, automatic: automatic)) {
                guard automatic else { return }
                do {
                    for remaining in (1...5).reversed() {
                        seconds = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    try Task.checkCancellation()
                    guard autoplay, grouping == .series, library.cancelledEpisodePlayback != session else { return }
                    library.playNextEpisode(next.id, after: session, sort: sort)
                } catch { /* Leaving this player or changing the next episode cancels the countdown. */ }
            }
        }
    }

    private struct Countdown: Equatable {
        let session: UUID
        let nextID: String
        let automatic: Bool
    }
}
