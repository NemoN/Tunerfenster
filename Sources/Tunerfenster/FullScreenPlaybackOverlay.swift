import SwiftUI

struct FullScreenPlaybackOverlay<Transport: View>: View {
    @ObservedObject var visibility: PlaybackControlsVisibility
    @EnvironmentObject private var window: PlaybackWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let title: String
    var detail: String? = nil
    var encrypted = false
    var liveMonitor: Monitor? = nil
    @ViewBuilder let transport: () -> Transport

    var body: some View {
        Group {
            if visibility.visible {
                VStack(spacing: 12) {
                    HStack(alignment: .center, spacing: 16) {
                        if let liveMonitor { FullScreenChannelLogo(monitor: liveMonitor) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.headline).lineLimit(1)
                            if let detail {
                                HStack(spacing: 6) {
                                    Text(detail).lineLimit(1)
                                    if encrypted {
                                        Image(systemName: "key.horizontal.fill")
                                            .help(L10n.text("encryptedStream")).accessibilityLabel(L10n.text("encryptedStream"))
                                            .accessibilityIdentifier("encryptedStream")
                                    }
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button { window.toggleFullScreen() } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 28, height: 28)
                        }.buttonStyle(.plain).help(L10n.text("exitFullScreen"))
                            .accessibilityLabel(L10n.text("exitFullScreen"))
                    }
                    if let liveMonitor { FullScreenLiveProgramme(monitor: liveMonitor) }
                    transport()
                }
                .frame(maxWidth: 980)
                .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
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

private struct FullScreenChannelLogo: View {
    @ObservedObject var monitor: Monitor
    @State private var logo: (key: String, image: NSImage)?

    private var logoKey: String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username,
         monitor.programmeChannel?.uuid ?? "", monitor.programmeChannel?.icon_public_url ?? "",
         String(monitor.channelIconRevision), monitor.connected ? "online" : "offline"].joined(separator: "\n")
    }

    var body: some View {
        ZStack {
            if let logo, logo.key == logoKey {
                Image(nsImage: logo.image).resizable().scaledToFit()
                    .frame(maxWidth: 80, maxHeight: 40)
                    .accessibilityLabel(L10n.text("channelLogo", monitor.programmeChannel?.name ?? ""))
            }
        }
        .frame(width: logo?.key == logoKey ? 80 : 0, height: 40)
        .task(id: logoKey) {
            let key = logoKey
            guard let channel = monitor.programmeChannel else { logo = nil; return }
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            logo = image.map { (key, $0) }
        }
    }
}

private struct FullScreenLiveProgramme: View {
    @ObservedObject var monitor: Monitor
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            if let event = monitor.programme?.current(at: context.date) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.title ?? L10n.text("programmeUntitled"))
                        .font(.callout.weight(.medium)).lineLimit(2)
                    HStack(spacing: 10) {
                        Text(L10n.time(event.startDate, seconds: false, format: clockFormat))
                        ProgressView(value: event.progress(at: context.date))
                            .accessibilityLabel(L10n.text("programmeProgress"))
                        Text(L10n.time(event.stopDate, seconds: false, format: clockFormat))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
