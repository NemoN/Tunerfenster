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
    let schedule: ProgrammeSchedule?
    let startBuffer: () -> Void
    var editing: (Bool) -> Void = { _ in }
    init(playback: Playback, monitor: Monitor, editing: @escaping (Bool) -> Void = { _ in }) {
        self.playback = playback
        schedule = monitor.programme
        startBuffer = { monitor.startTimeshift(for: playback) }
        self.editing = editing
    }

    init(playback: Playback, schedule: ProgrammeSchedule?, startBuffer: @escaping () -> Void,
         editing: @escaping (Bool) -> Void = { _ in }) {
        self.playback = playback
        self.schedule = schedule
        self.startBuffer = startBuffer
        self.editing = editing
    }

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
            let start = Self.programmeStart(schedule: schedule, position: playback.timeshiftPosition,
                                            epoch: epoch, range: actual)
            if playback.canStartTimeshift {
                Button {
                    startBuffer()
                } label: {
                    Label(L10n.text("timeshiftStart"), systemImage: "clock")
                }
                .buttonStyle(LiveTransportButtonStyle())
                .help(L10n.text("timeshiftStartHelp"))
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let message = playback.timeshiftUnavailableMessage ?? (actual == nil ? "timeshiftWaiting" : nil) {
                Label(L10n.text(message),
                      systemImage: "clock")
                    .font(.caption).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let revision = playback.streamRevision
                RecordingTimeline(value: Binding(get: { position - range.lowerBound }, set: { offset in
                    guard playback.streamRevision == revision, dragRevision == nil || dragRevision == revision else { return }
                    let target = range.lowerBound + offset
                    if dragRange != nil { dragTarget = target } else { seek(to: target, in: range) }
                }), maximum: range.upperBound - range.lowerBound, enabled: enabled,
                accessibilityTitle: L10n.text("timeshiftPosition"),
                style: .timeshift(programmeStartOffset: start.map { $0 - range.lowerBound }),
                previewSource: playback.timeshiftPreview(range: range, epoch: epoch),
                onEditingChanged: { active in
                    if active {
                        dragRange = range; dragTarget = position; dragRevision = playback.streamRevision
                        editing(true)
                    } else { resetDrag() }
                }, onEditingEnded: {
                    if let target = dragTarget, let dragRange, dragRevision == playback.streamRevision {
                        seek(to: target, in: dragRange)
                    }
                    resetDrag()
                }).id(revision).frame(height: 18)
            }
        }
        .onChange(of: playback.streamRevision) { _, _ in resetDrag() }.onDisappear { resetDrag() }
    }

    static func programmeStart(schedule: ProgrammeSchedule?, position: Double?, epoch: Double,
                               range: ClosedRange<Double>?) -> Double? {
        guard let position, let range, let event = schedule?.current(at: Date(timeIntervalSince1970: epoch + position)) else { return nil }
        let target = event.start - epoch
        return range.contains(target) ? target : nil
    }

    private func seek(to target: Double, in range: ClosedRange<Double>) {
        // The live edge keeps advancing while a drag holds the original range.
        if target >= range.upperBound, playback.timeshiftPausedAt == nil {
            if !playback.watchingLive { playback.returnToLive() }
        } else {
            playback.seekTimeshift(to: target)
        }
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
