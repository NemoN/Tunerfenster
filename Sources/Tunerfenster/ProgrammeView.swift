import SwiftUI

struct FocusedVideoBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct FocusedTunerView: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    let tile: AnyView
    @AppStorage("focusedDetailsVisible") private var detailsVisible = true
    @State private var handleHovered = false

    var body: some View {
        GeometryReader { geometry in
            let sideBySide = geometry.size.width >= 1000
            // Keep the video at the same structural position when the panels
            // collapse or move below it, so the VLC surface stays attached.
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                tile.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .anchorPreference(key: FocusedVideoBounds.self, value: .bounds) { $0 }
                detailsHandle(sideBySide: sideBySide)
                if detailsVisible {
                    if sideBySide {
                        details(compact: false, width: 320, height: geometry.size.height)
                            .frame(width: 320, height: geometry.size.height)
                    } else {
                        // Give height back to the video as the window shrinks.
                        // The compact minimum keeps the heading and current title visible.
                        let height = min(300, max(112, geometry.size.height - 440))
                        details(compact: true, width: geometry.size.width, height: height)
                            .frame(height: height)
                    }
                }
            }
        }
    }

    private func details(compact: Bool, width: CGFloat, height: CGFloat) -> some View {
        let name = monitor.viewingMode == .tv
            ? (compact ? "TunerfensterTVDetailsCompactV2" : "TunerfensterTVDetailsV1")
            : (compact ? "TunerfensterMosaicDetailsCompactV1" : "TunerfensterMosaicDetailsV1")
        return RecordingSplitView(name: name,
                           isVertical: compact, minimumFirst: compact ? 280 : 100, minimumSecond: compact ? 160 : 96,
                           initialFraction: compact ? 0.7 : 0.84, initialLength: compact ? width : height,
                           proportionalResize: compact) {
            ProgrammeView(monitor: monitor, tuner: tuner, compact: compact, titleOnly: compact && height < 140)
                .frame(maxHeight: .infinity)
        } second: {
            FocusedReceptionView(monitor: monitor, tuner: tuner, expands: true)
                .frame(maxHeight: .infinity)
        }
        .id(name)
    }

    private func detailsHandle(sideBySide: Bool) -> some View {
        let title = L10n.text(detailsVisible ? "hideProgrammeAndReception" : "showProgrammeAndReception")
        let symbol = sideBySide ? (detailsVisible ? "chevron.right" : "chevron.left") :
            (detailsVisible ? "chevron.down" : "chevron.up")
        return Button { detailsVisible.toggle() } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: sideBySide ? 24 : 64, height: sideBySide ? 96 : 24)
                .background {
                    DetailsHandleBackground(sideBySide: sideBySide, highlighted: handleHovered)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { handleHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(L10n.text(detailsVisible ? "visible" : "hidden"))
        .accessibilityIdentifier("focusedDetailsToggle")
        .frame(maxWidth: sideBySide ? nil : .infinity, maxHeight: sideBySide ? .infinity : nil)
    }
}

struct ProgrammeView: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    var scrolls = true
    var compact = false
    var titleOnly = false
    @State private var logo: (key: String, image: NSImage)?

    private var logoKey: String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username,
         monitor.programmeChannel?.uuid ?? "", monitor.programmeChannel?.icon_public_url ?? "",
         String(monitor.channelIconRevision), monitor.connected ? "online" : "offline"].joined(separator: "\n")
    }

    var body: some View {
        Group {
            if scrolls { ScrollView { programmeContent } }
            else { programmeContent }
        }
        .background { DetailPanelBackground() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("programmeGuide"))
        .task(id: logoKey) {
            let key = logoKey
            guard let channel = monitor.programmeChannel else { logo = nil; return }
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            logo = image.map { (key, $0) }
        }
    }

    private var programmeContent: some View {
            VStack(alignment: .leading, spacing: 8) {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    programmeHeader(current: monitor.programme?.current(at: context.date))
                }
                if !monitor.connected {
                    message(L10n.text("programmeOffline"))
                } else if monitor.paused {
                    message(L10n.text("programmePaused"))
                } else if monitor.preview(for: tuner) == nil {
                    message(L10n.text("programmeNoChannel"))
                } else if monitor.programmeChannel == nil {
                    message(L10n.text("programmeUnmapped"))
                } else if monitor.programmeLoading {
                    ProgressView(L10n.text("programmeLoading"))
                } else if let error = monitor.programmeError {
                    message(error.localizedDescription)
                    Button(L10n.text("retryProgramme")) { monitor.updateProgramme(force: true) }
                } else {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        let current = monitor.programme?.current(at: context.date)
                        let next = monitor.programme?.next(at: context.date)
                        VStack(alignment: .leading, spacing: 8) {
                            if let current {
                                programme(current, label: "programmeNow", prominent: true)
                                if !titleOnly {
                                    ProgrammeProgressLine(event: current, date: context.date)
                                    if monitor.viewingMode == .tv && !compact {
                                        recordingControls(current)
                                    }
                                    ProgrammeArtwork(api: monitor.programmeAPI, references: current.imageReferences)
                                    if let details = current.details {
                                        Text(details).font(.system(size: 14)).lineSpacing(1.5).textSelection(.enabled)
                                    }
                                }
                            } else {
                                message(L10n.text("programmeNoCurrent"))
                            }
                            if !titleOnly {
                                Divider()
                                if let next {
                                    programme(next, label: "programmeNext", prominent: false)
                                } else {
                                    message(L10n.text("programmeNoNext"))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, titleOnly ? 0 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AutomaticScrollIndicators())
    }

    private func programmeHeader(current: Programme?) -> some View {
        HStack(spacing: 8) {
            if let logo, logo.key == logoKey {
                ChannelLogoArtwork(image: logo.image).frame(width: 78, height: 33)
                    .accessibilityLabel(L10n.text("channelLogo", monitor.programmeChannel?.name ?? ""))
            } else {
                Text(monitor.preview(for: tuner)?.title ?? monitor.headerTuner(for: tuner).input.shortName)
                    .font(.headline).lineLimit(1)
            }
            Spacer()
            if current != nil && monitor.connected && !monitor.paused { LiveIndicator() }
            if compact, monitor.viewingMode == .tv, let current {
                recordingControls(current, compact: true)
            }
        }
    }

    private func recordingControls(_ event: Programme, compact: Bool = false) -> some View {
        ProgrammeRecordingControls(recorder: monitor.recorder, event: event,
                                   connected: monitor.connected && !monitor.paused,
                                   startedAt: monitor.recordingStartedAt(for: event), compact: compact, expands: !compact) {
            monitor.updateProgramme(force: true)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(ThemeColors.detailSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func programme(_ event: Programme, label: String, prominent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !prominent { Text(L10n.text(label).uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            ProgrammeSummary(event: event, clockFormat: clockFormat, prominent: prominent, titleOnly: titleOnly)
        }
    }
}

struct ProgrammeSummary: View {
    let event: Programme
    let clockFormat: ClockFormat
    var prominent = true
    var showsDate = false
    var titleOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsDate { Text(event.startDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L10n.language.locale))).font(.caption) }
            if !prominent && !titleOnly { timeRange }
            Text(event.title ?? L10n.text("programmeUntitled"))
                .font(.system(size: prominent ? 19 : 16, weight: .bold))
            if !titleOnly {
                if let subtitle = event.subtitle, !subtitle.isEmpty, subtitle != event.title {
                    Text(subtitle).font(.system(size: 14)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                }
                if prominent { timeRange.padding(.top, 3) }
            }
        }.textSelection(.enabled)
    }

    private var timeRange: some View {
        let times = L10n.time(event.startDate, seconds: false, format: clockFormat) + " – " +
            L10n.time(event.stopDate, seconds: false, format: clockFormat)
        let duration = L10n.text("minutesDuration", String(Int(max(0, event.stop - event.start) / 60)))
        return Text(prominent ? times + " · " + duration : times)
            .font(.system(size: 13)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).monospacedDigit()
    }

}

struct ProgrammeRecordingControls: View {
    @ObservedObject var recorder: Recorder
    let event: Programme
    let connected: Bool
    let startedAt: Date?
    var compact = false
    var expands = false
    let refreshProgramme: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var buttonFocused: Bool
    private var key: String { Recorder.key(event) }
    private var current: Programme { recorder.recording(for: event) }
    private var recording: Bool { recorder.isRecording(event) }
    private var restart: Bool { recorder.canRestart(event) }
    private var busy: Bool { recorder.pending.contains(key) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if recording {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 8) {
                        if !reduceMotion && scenePhase != .background {
                            let pulse = Int(context.date.timeIntervalSince1970 / 0.8).isMultiple(of: 2)
                            recordingButton(tint: pulse ? ThemeColors.recording : ThemeColors.recordingPulse)
                                .animation(.easeInOut(duration: 0.6), value: pulse)
                        } else {
                            recordingButton(tint: ThemeColors.recording)
                        }
                        if !busy, let elapsed = RecordingElapsed.label(since: startedAt, at: context.date) {
                            Text(elapsed)
                                .font(.callout).foregroundStyle(ThemeColors.detailSecondary)
                                .monospacedDigit().fixedSize()
                                .accessibilityLabel(L10n.text("recordingElapsed"))
                                .accessibilityValue(elapsed)
                        }
                    }
                }
                if !compact { Text(L10n.text("recordingActive")).font(.caption).foregroundStyle(.secondary) }
            } else if restart {
                recordingButton(tint: ThemeColors.recording)
                if !compact {
                    Text(L10n.text("recordingKept")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                availability
            } else if current.recordingIsFinished || recorder.stopped.contains(current.dvrUuid ?? "") {
                Label(L10n.text("recordingStopped"), systemImage: "checkmark.circle").font(.callout)
                if !compact {
                    Text(L10n.text("recordingKept")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if current.hasRecording || recorder.submitted.contains(key) {
                Label(L10n.text(recorder.submitted.contains(key) ? "recordingRequested" : "recordingExists"), systemImage: "checkmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                recordingButton(tint: ThemeColors.recording)
                availability
            }
            if current.recordingHasError {
                Label(L10n.text("recordingServerError"), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(ThemeColors.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let error = recorder.errors[key] {
                Text(error.localizedDescription).font(.caption).foregroundStyle(ThemeColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: "\(key)/\(event.dvrUuid ?? "")/\(connected)") {
            guard connected else { return }
            await recorder.refreshAvailability()
            while !Task.isCancelled {
                await recorder.refreshRecording(event)
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
            }
        }
    }

    @ViewBuilder private var availability: some View {
        if recorder.checking {
            ProgressView(L10n.text("recordingChecking")).controlSize(.small)
        } else if let error = recorder.availabilityError {
            Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.text("recordingCheckAgain")) { Task { await recorder.refreshAvailability(force: true) } }
                .font(.caption)
        }
    }

    private func recordingButton(tint: Color) -> some View {
        let title = L10n.text(recording ? (busy ? "recordingStopping" : "stopRecording") : (busy ? "recordingRequesting" : (restart ? "recordAgain" : "recordUntilEnd")))
        return Button {
            let stop = recording
            Task {
                if stop { await recorder.stop(event) }
                else { await recorder.record(event) }
                refreshProgramme()
            }
        } label: {
            if recording {
                Text(title)
            } else {
                Label { Text(title).foregroundStyle(Color(nsColor: .labelColor)) } icon: { Image(systemName: "record.circle").foregroundStyle(Color(nsColor: WorkspacePalette.live)) }
            }
        }
        .buttonStyle(RecordingButtonStyle(color: tint, compact: compact, expands: expands && !recording))
        .fixedSize(horizontal: !expands || recording, vertical: true)
        .focused($buttonFocused)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(buttonFocused ? Color.accentColor : .clear, lineWidth: 2))
        .disabled(!connected || (recording ? !recorder.canStop(event) : !recorder.canRecord(event)))
        .help(L10n.text(recording ? "stopRecordingHelp" : (restart ? "recordAgainHelp" : "recordUntilEndHelp")))
        .accessibilityValue(recording ? L10n.text("recordingActive") : "")
    }
}

struct RecordingButtonStyle: ButtonStyle {
    let color: Color
    var compact = false
    var expands = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 14, weight: .medium))
            .padding(.horizontal, compact ? 8 : 12)
            .frame(maxWidth: expands ? .infinity : nil, minHeight: compact ? 26 : 34)
            .foregroundStyle(color)
            .background {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: WorkspacePalette.control))
                    .brightness(configuration.isPressed ? -0.08 : 0)
            }
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: WorkspacePalette.controlBorder)) }
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.45)
    }
}
