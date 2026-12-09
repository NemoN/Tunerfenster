import SwiftUI

struct RecordingTransportView: View {
    @EnvironmentObject private var window: PlaybackWindow
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var library: RecordingLibrary
    @ObservedObject var playback: Playback
    @ObservedObject private var preferences: CommercialPreferences
    let item: SavedRecording
    var fullScreen = false
    var onEditingChanged: (Bool) -> Void = { _ in }

    init(library: RecordingLibrary, playback: Playback, item: SavedRecording,
         fullScreen: Bool = false, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.library = library; self.playback = playback; self.item = item
        self.fullScreen = fullScreen; self.onEditingChanged = onEditingChanged
        preferences = library.commercialPreferences
    }

    var body: some View {
        let needsStart = !library.playbackRequested
        let replay = playback.ended || playback.failed || library.playbackError != nil
        let position = needsStart || playback.restoringPosition ? Double(library.progress(for: item).position) : playback.positionSeconds
        let hasDuration = !needsStart && playback.durationSeconds > 0
        let duration = hasDuration ? playback.durationSeconds : library.commercialFileDuration ?? item.recordedDuration
        let estimated = hasDuration ? playback.timelineEstimated : duration > 0
        let request = library.playRequest
        let scrubber = HStack(spacing: 6) {
            Text(Self.time(position)).monospacedDigit().font(.system(size: 12, weight: .medium)).fixedSize()
            RecordingTimeline(value: Binding(get: { position }, set: { library.seekPlayback(to: $0) }),
                              maximum: max(duration, position, 1), enabled: !needsStart && playback.canSeek,
                              commercialBreaks: library.commercialBreaks,
                              previewSource: RecordingPreviewSource(id: request) {
                                  await library.openScrubPreview(for: request)
                              },
                              onEditingChanged: { editing in library.setTimelineEditing(editing); onEditingChanged(editing) },
                              onEditingEnded: { library.savePlaybackPosition() })
                .frame(height: 24)
            Text((estimated ? "≈ " : "") + Self.time(duration)).monospacedDigit().font(.system(size: 12, weight: .medium)).fixedSize()
                .help(L10n.text(estimated ? "estimatedRecordingDuration" : "recordingDuration"))
        }
        RecordingTransportLayout {
            HStack(spacing: 10) {
                Button { Task { await library.play(item, fromBeginning: true, preserveSource: true) } } label: {
                    Image(systemName: "backward.end.fill").frame(width: 28, height: 28)
                }.help(L10n.text("recordingPlayFromBeginning"))
                    .accessibilityLabel(L10n.text("recordingPlayFromBeginning"))
                    .disabled(library.opening || (!item.canPlay && !library.hasLocalFile(item)))
                Button { library.togglePause() } label: {
                    Image(systemName: needsStart ? "play.fill" : replay ? "arrow.counterclockwise" : playback.isPaused ? "play.fill" : "pause.fill")
                        .frame(width: 28, height: 28)
                }.help(needsStart ? library.progress(for: item).playLabel : L10n.text(replay ? "replayRecording" : "recordingTogglePause"))
                    .accessibilityLabel(needsStart ? library.progress(for: item).playLabel : L10n.text(replay ? "replayRecording" : playback.isPaused ? "resumeRecording" : "pauseRecording"))
                    .accessibilityIdentifier("recordingPlaybackToggle")
                    .disabled(library.opening || (!item.canPlay && !library.hasLocalFile(item)))
            }
            scrubber
            HStack(spacing: 10) {
                PlaybackTrackMenu(playback: playback)
                Button { library.toggleMute() } label: {
                    Image(systemName: library.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 28, height: 28)
                }.help(L10n.text(library.muted ? "unmuteHelp" : "muteHelp"))
                    .accessibilityLabel(L10n.text("recordingAudio"))
                    .accessibilityValue(L10n.text(library.muted ? "audioMuted" : "audioOn"))
                    .disabled(needsStart)
                if !fullScreen {
                    Button(action: window.toggleFullScreen) { Image(systemName: "viewfinder") }
                        .disabled(needsStart).accessibilityLabel(L10n.text("fullScreen"))
                }
            }
        }
        .buttonStyle(.plain)
        .font(fullScreen ? .title3 : .body)
        .onChange(of: preferences.host) { _, _ in library.loadCommercials(force: true) }
        .onChange(of: preferences.port) { _, _ in library.loadCommercials(force: true) }
    }

    static func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds.isFinite ? seconds : 0))
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) :
            String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// Keeps the same native slider as the controls move between one and two rows.
private struct RecordingTransportLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 500
        let placement = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: placement.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let leading = subviews[0].sizeThatFits(.unspecified)
        let trailing = subviews[2].sizeThatFits(.unspecified)
        let controlsHeight = max(leading.height, trailing.height)
        let minimumRow = leading.width + trailing.width + 20 + 200
        // First move both ends of the scrubber clear of the buttons, then merge the rows.
        let inset = layoutProgress(width, from: minimumRow, to: minimumRow + 70)
        let merge = layoutProgress(width, from: minimumRow + 70, to: minimumRow + 130)
        let left = inset * (leading.width + 10)
        let right = inset * (trailing.width + 10)
        let sliderWidth = max(0, width - left - right)
        let sliderHeight = subviews[1].sizeThatFits(ProposedViewSize(width: sliderWidth, height: nil)).height
        let buttonsY = (sliderHeight + 2) * (1 - merge)
        return [
            CGRect(origin: CGPoint(x: 0, y: buttonsY + (controlsHeight - leading.height) / 2), size: leading),
            CGRect(x: left, y: max(0, (controlsHeight - sliderHeight) / 2) * merge, width: sliderWidth, height: sliderHeight),
            CGRect(origin: CGPoint(x: width - trailing.width, y: buttonsY + (controlsHeight - trailing.height) / 2), size: trailing)
        ]
    }
}

struct RecordingPlaybackStatus: View {
    @ObservedObject var playback: Playback
    let item: SavedRecording
    var body: some View {
        let duration = playback.durationSeconds > 0 ? playback.durationSeconds : item.recordedDuration
        Text(L10n.text("workspacePlayback"))
        Text(RecordingTransportView.time(playback.positionSeconds) + " / " + RecordingTransportView.time(duration))
            .monospacedDigit()
    }
}
