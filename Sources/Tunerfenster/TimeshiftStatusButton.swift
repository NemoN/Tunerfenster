import SwiftUI

struct TimeshiftDelay {
    let seconds: Int

    init(edge: TimeInterval, position: TimeInterval) {
        seconds = Int(max(0, edge - position))
    }

    var text: String { String(format: "−%d:%02d", seconds / 60, seconds % 60) }
    var description: String { L10n.count(seconds, one: "timeshiftBehindOne", many: "timeshiftBehind") }
}

struct TimeshiftStatusButton: View {
    @ObservedObject var playback: Playback
    let schedule: ProgrammeSchedule?
    @EnvironmentObject private var window: PlaybackWindow
    @State private var presented = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let range = playback.timeshiftRange {
                let live = playback.watchingLive && playback.timeshiftPausedAt == nil
                let delay = TimeshiftDelay(edge: range.upperBound, position: playback.timeshiftPosition ?? range.upperBound)
                let pausedAtEdge = playback.timeshiftPausedAt != nil && delay.seconds == 0
                Button { presented.toggle() } label: {
                    HStack(spacing: 5) {
                        if live {
                            Circle().fill(Color.red).frame(width: 7, height: 7)
                            Text(verbatim: "LIVE").font(.system(size: 11, weight: .bold))
                        } else {
                            Text(verbatim: pausedAtEdge ? L10n.text("pause") : delay.text)
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        }
                        Image(systemName: presented ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9, weight: .bold)).opacity(0.8)
                    }
                    .padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
                    .background {
                        if presented {
                            RoundedRectangle(cornerRadius: 6).fill(PlayerDialogStyle.activeButton)
                        } else if !live {
                            RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.14))
                        }
                    }
                }
                .buttonStyle(LiveTransportButtonStyle()).fixedSize()
                .help(L10n.text("timeshiftBufferDetails"))
                .accessibilityLabel(L10n.text("timeshiftBufferDetails"))
                .accessibilityValue(live ? "LIVE" : pausedAtEdge ? L10n.text("pause") : delay.description)
                .playerDialog(isPresented: $presented, width: 274, controller: window) {
                    TimeshiftBufferDetails(playback: playback, schedule: schedule, close: { presented = false })
                        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 17)
                }
            } else if playback.isPlaying && playback.watchingLive {
                LiveIndicator(onVideo: true)
            }
        }
        .onChange(of: playback.streamRevision) { _, _ in presented = false }
    }
}

struct TimeshiftBufferDetails: View {
    @ObservedObject var playback: Playback
    let schedule: ProgrammeSchedule?
    var mini = false
    let close: () -> Void
    @State private var exporting = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let range = playback.timeshiftRange {
                let epoch = context.date.timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
                let position = playback.timeshiftPosition
                let usage = playback.localTimeshiftUsage
                let server = playback.usesServerTimeshift
                let start = TimeshiftTimeline.programmeStart(schedule: schedule, position: position, epoch: epoch, range: range)
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        PlayerDialogHeader(title: L10n.text(server ? "timeshiftBufferServer" : "timeshiftBufferMac"),
                                           icon: server ? "server.rack" : "internaldrive", close: close)
                        HStack(spacing: 6) {
                            Text(verbatim: time(range.lowerBound, epoch) + " – " + time(range.upperBound, epoch))
                            if mini, !playback.watchingLive, let position {
                                let delay = TimeshiftDelay(edge: range.upperBound, position: position)
                                Text(verbatim: delay.text).accessibilityLabel(delay.description)
                            }
                        }
                        .padding(.leading, 26)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(PlayerDialogStyle.note)
                    }
                    if let usage {
                        let duration = bufferTime(usage.bufferedSeconds)
                        let limit = bufferTime(usage.durationLimit)
                        let size = bufferSize(usage.occupiedBytes)
                        let capacity = bufferSize(usage.storageLimit)
                        VStack(spacing: 13) {
                            usageRow("timeshiftBufferDuration", value: duration, limit: limit,
                                     fraction: usage.bufferedSeconds / max(1, usage.durationLimit))
                            usageRow("timeshiftBufferStorage", value: size, limit: capacity,
                                     fraction: Double(usage.occupiedBytes) / Double(max(1, usage.storageLimit)))
                        }
                        .padding(.top, 6)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L10n.text("timeshiftBufferUsageDescription", duration, limit, size, capacity))
                    }
                    if let start {
                        Divider()
                        Button {
                            close()
                            playback.seekTimeshift(to: start)
                        } label: {
                            Label(L10n.text("timeshiftProgrammeStart"), systemImage: "backward.end.fill")
                        }
                        .disabled(playback.seekingTimeshift || range.upperBound - range.lowerBound < 1)
                        if usage != nil, let position,
                           let event = schedule?.current(at: Date(timeIntervalSince1970: epoch + position)) {
                            Button { save(event, epoch: epoch) } label: {
                                Label(L10n.text(exporting ? "bufferWriting" : "bufferSave"),
                                      systemImage: exporting ? "hourglass" : "square.and.arrow.down")
                            }
                            .disabled(exporting)
                        }
                    }
                    if !mini, !playback.watchingLive {
                        Button {
                            close()
                            playback.returnToLive()
                        } label: {
                            Label(L10n.text("timeshiftLive"), systemImage: "forward.end.fill")
                        }
                        .disabled(playback.seekingTimeshift)
                    }
                }
                .font(.callout.monospacedDigit())
                .buttonStyle(.link)
            }
        }
    }

    private func usageRow(_ key: String, value: String, limit: String, fraction: Double) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(L10n.text(key))
                Spacer(minLength: 0)
                Text(verbatim: value).fontWeight(.medium)
                Text(verbatim: "/ " + limit).foregroundStyle(PlayerDialogStyle.note)
            }
            .font(.system(size: 12.5).monospacedDigit())
            GeometryReader { proxy in
                Capsule().fill(PlayerDialogStyle.rail)
                    .overlay(alignment: .leading) {
                        Capsule().fill(PlayerDialogStyle.meter)
                            .frame(width: proxy.size.width * min(1, max(0, fraction)))
                    }
            }
            .frame(height: 4)
        }
    }

    private func save(_ event: Programme, epoch: TimeInterval) {
        guard let reader = playback.bufferedProgramme(from: event.start - epoch, until: event.stop - epoch) else {
            NSAlert(error: AppError.message("bufferLost")).runModal()
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (event.title ?? "Tunerfenster").replacingOccurrences(of: "/", with: "-") + ".ts"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            exporting = true
            Task {
                defer { exporting = false }
                do { try await Task.detached(priority: .utility) { try reader.export(to: url) }.value }
                catch { NSAlert(error: AppError.context("fileSaveFailed", .wrapping(error))).runModal() }
            }
        }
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
}
