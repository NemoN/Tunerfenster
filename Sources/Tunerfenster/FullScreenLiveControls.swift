import SwiftUI

struct FullScreenLiveControls: View {
    @EnvironmentObject private var window: PlaybackWindow
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    @ObservedObject var playback: Playback
    let serverID: String
    @Binding var choosingChannel: Bool
    let reverseChannelKeys: Bool

    private var hasTimeshift: Bool { monitor.viewingMode == .tv && monitor.timeshiftMode != .off }

    var body: some View {
        let preview = monitor.preview(for: tuner)
        let title = preview?.title ?? tuner.input.shortName
        let input = monitor.headerTuner(for: tuner).input
        if hasTimeshift {
            TimeshiftTimeline(playback: playback, monitor: monitor, editing: window.controls.interact)
        }
        FullScreenControlRow {
            FullScreenLiveInfo(monitor: monitor, playback: playback, channel: monitor.programmeChannel,
                               schedule: monitor.programme, title: title, input: input.shortName,
                               encrypted: monitor.connected && !monitor.paused && preview?.encrypted == true,
                               recording: monitor.recordingInputIDs.contains(input.id), hasTimeshift: hasTimeshift)
        } playback: {
            if hasTimeshift { TimeshiftControls(playback: playback) }
        } tools: {
            HStack(spacing: 3) {
                Button { monitor.switchFocusedChannel(direction: -1) } label: {
                    Image(systemName: "chevron.up").frame(width: 28, height: 28)
                }
                .help(L10n.text("previousChannelHelp", reverseChannelKeys ? "↓" : "↑"))
                .accessibilityLabel(L10n.text("previousChannel"))
                Button { monitor.switchFocusedChannel(direction: 1) } label: {
                    Image(systemName: "chevron.down").frame(width: 28, height: 28)
                }
                .help(L10n.text("nextChannelHelp", reverseChannelKeys ? "↑" : "↓"))
                .accessibilityLabel(L10n.text("nextChannel"))
                if monitor.viewingMode == .tv {
                    ChannelSelectionButton(monitor: monitor, tuner: tuner, presented: $choosingChannel,
                                           title: L10n.text("channelList"), iconOnly: true)
                        .frame(width: 28, height: 28)
                        .onChange(of: choosingChannel) { _, shown in window.controls.interact(shown) }
                    TVChannelGroupButton(monitor: monitor, serverID: serverID, playbackWindow: window)
                }
                if let channel = monitor.programmeChannel {
                    PlayerGuideButton(monitor: monitor, channel: channel, player: playback, visibility: window.controls)
                        .frame(width: 28, height: 28)
                }
            }
            .padding(.trailing, 10)
            Button { monitor.toggleAudio(tuner.id) } label: {
                Image(systemName: monitor.audioID == tuner.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .help(L10n.text(monitor.audioID == tuner.id ? "muteHelp" : "unmuteHelp"))
            .accessibilityLabel(L10n.text("audioForChannel", title))
            .accessibilityValue(L10n.text(monitor.audioID == tuner.id ? "audioOn" : "audioMuted"))
            PlaybackTrackMenu(playback: playback, live: true)
        }
    }
}

struct FullScreenLiveInfo: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    let channel: Channel?
    let schedule: ProgrammeSchedule?
    let title: String
    var input: String? = nil
    var encrypted = false
    var recording = false
    let hasTimeshift: Bool

    var body: some View {
        HStack(spacing: 0) {
            if let channel {
                FullScreenChannelLogo(monitor: monitor, channel: channel)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(title)
                    if encrypted {
                        Image(systemName: "key.horizontal.fill")
                            .font(.caption).help(L10n.text("encryptedStream"))
                            .accessibilityLabel(L10n.text("encryptedStream"))
                            .accessibilityIdentifier("encryptedStream")
                    }
                    if recording {
                        Image(systemName: "record.circle.fill").foregroundStyle(ThemeColors.recording)
                            .accessibilityLabel(L10n.text("recordingActive"))
                    }
                    if hasTimeshift {
                        TimeshiftStatusButton(playback: playback, schedule: schedule)
                    } else if playback.isPlaying && playback.watchingLive && !monitor.paused {
                        LiveIndicator(onVideo: true)
                    }
                    if let input, input != title {
                        Text(input).lineLimit(1).font(.caption)
                            .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                            .layoutPriority(-1).help(input)
                    }
                }
                FullScreenLiveProgramme(schedule: schedule, playback: playback)
            }
        }
    }
}

private struct FullScreenChannelLogo: View {
    @ObservedObject var monitor: Monitor
    let channel: Channel
    @State private var logo: (key: String, image: NSImage)?

    private var logoKey: String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username,
         channel.uuid, channel.icon_public_url ?? "", String(monitor.channelIconRevision),
         monitor.connected ? "online" : "offline"].joined(separator: "\n")
    }

    var body: some View {
        ZStack {
            if let logo, logo.key == logoKey {
                ChannelLogoArtwork(image: logo.image)
                    .frame(width: 56, height: 30).padding(.trailing, 10)
                    .accessibilityLabel(L10n.text("channelLogo", channel.name))
            }
        }
        .task(id: logoKey) {
            let key = logoKey
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            logo = image.map { (key, $0) }
        }
    }
}

private struct FullScreenLiveProgramme: View {
    let schedule: ProgrammeSchedule?
    @ObservedObject var playback: Playback
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = playback.programmeTime(now: context.date)
            if let event = schedule?.current(at: position) {
                let name = event.title ?? L10n.text("programmeUntitled")
                HStack(spacing: 10) {
                    Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).help(name)
                    HStack(spacing: 6) {
                        Text(L10n.time(event.startDate, seconds: false, format: clockFormat))
                        ProgressView(value: event.progress(at: position))
                            .progressViewStyle(.linear).controlSize(.mini).tint(.white)
                            .scaleEffect(x: 1, y: 0.5)
                            .frame(width: 44)
                            .accessibilityLabel(L10n.text("programmeProgress"))
                            .help(L10n.text("minutesRemaining", String(event.remainingMinutes(at: position))))
                        Text(L10n.time(event.stopDate, seconds: false, format: clockFormat))
                    }
                    .font(.caption.monospacedDigit()).fixedSize()
                }
                .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            }
        }
    }
}
