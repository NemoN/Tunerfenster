import SwiftUI

struct TimeshiftControls: View {
    @ObservedObject var playback: Playback
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let ready = playback.timeshiftRange != nil && !playback.seekingTimeshift
            let canGoLive = playback.canPauseTimeshift && !playback.seekingTimeshift && !playback.watchingLive
            let paused = playback.timeshiftPausedAt != nil
            HStack(spacing: 4) {
                if !compact {
                    button("gobackward.30", "timeshiftRewind", playback.rewindTimeshift).disabled(!ready)
                }
                button(paused ? "play.fill" : "pause.fill", paused ? "resume" : "pause",
                       playback.toggleTimeshiftPause, prominent: true)
                    .disabled(!playback.canPauseTimeshift || playback.seekingTimeshift)
                if compact {
                    Menu {
                        Button(L10n.text("timeshiftRewind"), action: playback.rewindTimeshift).disabled(!ready)
                        Button(L10n.text("timeshiftLive"), action: playback.returnToLive).disabled(!canGoLive)
                    } label: { Image(systemName: "gobackward").frame(width: 28, height: 28) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .disabled(!ready && !canGoLive).accessibilityLabel(L10n.text("timeshift"))
                    .help(playback.timeshiftSourceHelp)
                } else {
                    button("forward.end.fill", "timeshiftLive", playback.returnToLive).disabled(!canGoLive)
                }
                if !compact, !playback.watchingLive, let edge = playback.timeshiftRange?.upperBound,
                   let position = playback.timeshiftPosition {
                    let seconds = Int(max(0, edge - position))
                    Text(verbatim: String(format: "−%d:%02d", seconds / 60, seconds % 60))
                        .font(.caption.monospacedDigit()).fixedSize()
                        .accessibilityLabel(L10n.text("timeshiftBehind", String(seconds)))
                }
            }
        }
    }

    private func button(_ symbol: String, _ key: String, _ action: @escaping () -> Void, prominent: Bool = false) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 13 : 15, weight: .semibold))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(LiveTransportButtonStyle(prominent: prominent))
        .help(key == "timeshiftRewind" ? L10n.text(key) + "\n" + playback.timeshiftSourceHelp : L10n.text(key)).accessibilityLabel(L10n.text(key))
    }
}

struct TimeshiftTimeline: View {
    @ObservedObject var playback: Playback
    @ObservedObject var monitor: Monitor
    var editing: (Bool) -> Void = { _ in }
    @State private var dragRange: ClosedRange<Double>?
    @State private var dragTarget: Double?
    @State private var dragRevision: UUID?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = ProcessInfo.processInfo.systemUptime
            let epoch = context.date.timeIntervalSince1970 - now
            let actual = playback.timeshiftRange
            let range = dragRange ?? actual ?? now...now
            let position = dragTarget ?? playback.timeshiftPosition ?? range.upperBound
            let enabled = actual.map { $0.upperBound - $0.lowerBound >= 1 } == true && !playback.seekingTimeshift
            let start = Self.programmeStart(schedule: monitor.programme, position: playback.timeshiftPosition,
                                            epoch: epoch, range: actual)
            VStack(spacing: 3) {
                bufferStatus
                if playback.canStartTimeshift {
                    Button {
                        monitor.startTimeshift(for: playback)
                    } label: {
                        Label(L10n.text("timeshiftStart"), systemImage: "clock")
                    }
                    .buttonStyle(LiveTransportButtonStyle())
                    .help(L10n.text("timeshiftStartHelp"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let message = playback.timeshiftUnavailableMessage ?? (actual == nil ? "timeshiftWaiting" : nil) {
                    Label(L10n.text(message),
                          systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        let revision = playback.streamRevision
                        RecordingTimeline(value: Binding(get: { position - range.lowerBound }, set: { offset in
                            guard playback.streamRevision == revision, dragRevision == nil || dragRevision == revision else { return }
                            let target = range.lowerBound + offset
                            if dragRange != nil { dragTarget = target } else { playback.seekTimeshift(to: target) }
                        }), maximum: range.upperBound - range.lowerBound, enabled: enabled,
                        accessibilityTitle: L10n.text("timeshiftPosition"),
                        style: .timeshift(programmeStartOffset: start.map { $0 - range.lowerBound }),
                        onEditingChanged: { active in
                            if active {
                                dragRange = range; dragTarget = position; dragRevision = playback.streamRevision
                                editing(true)
                            }
                        }, onEditingEnded: {
                            if let target = dragTarget, dragRevision == playback.streamRevision { playback.seekTimeshift(to: target) }
                            resetDrag()
                        }).id(revision).frame(height: 18)

                        HStack(spacing: 6) {
                            Text(time(range.lowerBound, epoch)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                            Spacer(minLength: 0)
                            if dragTarget != nil {
                                let delay = Int(max(0, (actual?.upperBound ?? position) - position))
                                Text(time(position, epoch) + String(format: "  −%d:%02d", delay / 60, delay % 60))
                                    .fontWeight(.semibold)
                            } else if let start {
                                Button { playback.seekTimeshift(to: start) } label: {
                                    Label(L10n.text("timeshiftProgrammeStart"), systemImage: "backward.end.fill")
                                        .padding(.horizontal, 4)
                                }
                                .buttonStyle(LiveTransportButtonStyle()).disabled(!enabled)
                                .help(L10n.text("timeshiftProgrammeStart"))
                            }
                            Spacer(minLength: 0)
                            Text(time(range.upperBound, epoch)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                        }
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .lineLimit(1).frame(height: 18)
                    }
                }
            }
        }
        .onChange(of: playback.streamRevision) { _, _ in resetDrag() }.onDisappear { resetDrag() }
    }

    @ViewBuilder private var bufferStatus: some View {
        if playback.usesServerTimeshift {
            Label(L10n.text("timeshiftBufferServer"), systemImage: "server.rack")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let usage = playback.localTimeshiftUsage {
            let duration = bufferTime(usage.bufferedSeconds)
            let durationLimit = bufferTime(usage.durationLimit)
            let storage = bufferSize(usage.occupiedBytes)
            let storageLimit = bufferSize(usage.storageLimit)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(L10n.text("timeshiftBufferMac"), systemImage: "internaldrive")
                    .fixedSize()
                Spacer(minLength: 0)
                Text(L10n.text("timeshiftBufferUsage", duration, durationLimit, storage, storageLimit))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(L10n.text("timeshiftBufferUsageDescription", duration, durationLimit, storage, storageLimit))
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    static func programmeStart(schedule: ProgrammeSchedule?, position: Double?, epoch: Double,
                               range: ClosedRange<Double>?) -> Double? {
        guard let position, let range, let event = schedule?.current(at: Date(timeIntervalSince1970: epoch + position)) else { return nil }
        let target = event.start - epoch
        return range.contains(target) ? target : nil
    }
    private func time(_ value: Double, _ epoch: Double) -> String {
        L10n.time(Date(timeIntervalSince1970: epoch + value))
    }

    private func bufferTime(_ duration: TimeInterval) -> String {
        let seconds = Int(duration)
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func bufferSize(_ bytes: Int64) -> String {
        let kib = Int64(1024), mib = kib * 1024, gib = mib * 1024
        let (divisor, unit) = bytes >= gib ? (gib, "GiB") : bytes >= mib ? (mib, "MiB") : (kib, "KiB")
        let value = (Double(bytes) / Double(divisor)).formatted(.number.locale(L10n.language.locale).precision(.fractionLength(0...1)))
        return "\(value) \(unit)"
    }
    private func resetDrag() {
        if dragRange != nil { editing(false) }
        dragRange = nil; dragTarget = nil; dragRevision = nil
    }
}

/// Shared by the controls on video and the adaptive mini-player popover.
struct LiveTransportButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, prominent: prominent)
    }

    private struct Face: View {
        let configuration: ButtonStyle.Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorScheme) private var scheme
        @State private var hovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(prominent ? (scheme == .dark ? Color.black : .white) : .primary)
                .background {
                    if prominent {
                        Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.72 : hovered ? 0.9 : 1))
                    } else if enabled && (hovered || configuration.isPressed) {
                        RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed ? 0.22 : 0.13))
                    }
                }
                .opacity(enabled ? 1 : 0.42)
                .onHover { hovered = $0 }
        }
    }
}
