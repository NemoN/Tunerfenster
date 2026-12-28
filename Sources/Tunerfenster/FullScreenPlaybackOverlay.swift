import SwiftUI

struct FullScreenPlaybackOverlay<Transport: View>: View {
    @ObservedObject var visibility: PlaybackControlsVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ViewBuilder let transport: () -> Transport

    var body: some View {
        Group {
            if visibility.visible {
                VStack(spacing: 4) {
                    transport()
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 16)
                .background { VideoControlsBackground(edge: .bottom) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L10n.text("playbackControls"))
                .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: visibility.visible)
        .onChange(of: voiceOver, initial: true) { _, value in visibility.useAccessibility(value) }
        .onDisappear { visibility.interact(false) }
    }
}

/// Keep title, playback and track controls in the same places for TV and recordings.
struct FullScreenControlRow<Info: View, PlaybackButtons: View, Tools: View>: View {
    @EnvironmentObject private var window: PlaybackWindow
    @ViewBuilder let info: () -> Info
    @ViewBuilder let playback: () -> PlaybackButtons
    @ViewBuilder let tools: () -> Tools

    var body: some View {
        FullScreenControlLayout {
            info().frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) { playback() }
            HStack(spacing: 4) {
                tools()
                Button(action: window.toggleFullScreen) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .help(L10n.text("exitFullScreen"))
                .accessibilityLabel(L10n.text("exitFullScreen"))
            }
        }
        .buttonStyle(LiveTransportButtonStyle())
        .font(.system(size: 15, weight: .medium))
    }
}

/// Move metadata above the buttons on narrow displays without replacing the controls
/// or dismissing an open popover when the window changes size.
struct FullScreenControlLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 980
        let frames = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        Self.frames(width: width, playback: subviews[1].sizeThatFits(.unspecified),
                    tools: subviews[2].sizeThatFits(.unspecified)) { available in
            subviews[0].sizeThatFits(ProposedViewSize(width: available, height: nil)).height
        }
    }

    static func frames(width: CGFloat, playback: CGSize, tools: CGSize, infoHeight: (CGFloat) -> CGFloat) -> [CGRect] {
        let gap: CGFloat = 14
        let toolsX = max(0, width - tools.width)
        let playbackX = min((width - playback.width) / 2, toolsX - gap - playback.width)
        let available = (playback.width > 0 ? playbackX : toolsX) - gap
        let stacked = available < 280
        let infoWidth = stacked ? width : available
        let height = infoHeight(infoWidth)
        let rowHeight = max(playback.height, tools.height, stacked ? 0 : height)
        let buttonsY = stacked ? height + 6 : 0
        let separateTools = playback.width > 0 && toolsX < playback.width + gap
        return [
            CGRect(x: 0, y: stacked ? 0 : (rowHeight - height) / 2, width: infoWidth, height: height),
            CGRect(x: stacked ? 0 : playbackX, y: buttonsY + (rowHeight - playback.height) / 2,
                   width: playback.width, height: playback.height),
            CGRect(x: toolsX, y: buttonsY + (rowHeight - tools.height) / 2 + (separateTools ? rowHeight + 4 : 0),
                   width: tools.width, height: tools.height)
        ]
    }
}
