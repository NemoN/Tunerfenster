import SwiftUI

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
        let name = compact ? "TunerfensterMosaicDetailsCompactV1" : "TunerfensterMosaicDetailsV1"
        let minimumReception = compact ? 160 : min(200, max(96, height - 120))
        return RecordingSplitView(name: name,
                           isVertical: compact, minimumFirst: compact ? 280 : 100, minimumSecond: minimumReception,
                           initialFraction: compact ? 0.7 : 0.76, initialLength: compact ? width : height,
                           proportionalResize: compact) {
            ProgrammeView(monitor: monitor, tuner: tuner)
        } second: {
            ReceptionInspector(monitor: monitor, tuner: tuner, scrolls: true)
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
    @State private var logo: (key: String, image: NSImage)?

    private var logoKey: String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username,
         monitor.programmeChannel?.uuid ?? "", monitor.programmeChannel?.icon_public_url ?? "",
         String(monitor.channelIconRevision), monitor.connected ? "online" : "offline"].joined(separator: "\n")
    }

    var body: some View {
        ScrollView { programmeContent }
            .frame(maxHeight: .infinity)
            .recordingPanel(fill: WorkspacePalette.detailPanelFill)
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
                                ProgrammeProgressLine(event: current, date: context.date)
                                if !monitor.connection.isRemote { recordingControls(current) }
                                ProgrammeArtwork(api: monitor.programmeAPI, references: current.imageReferences,
                                                 detail: current.details)
                            } else {
                                message(L10n.text("programmeNoCurrent"))
                            }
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
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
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
        }
    }

    private func recordingControls(_ event: Programme) -> some View {
        ProgrammeRecordingControls(recorder: monitor.recorder, api: monitor.programmeAPI, event: event,
                                   connected: monitor.connected && !monitor.paused,
                                   startedAt: monitor.recordingStartedAt(for: event), expands: true) {
            monitor.updateProgramme(force: true)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(ThemeColors.detailSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func programme(_ event: Programme, label: String, prominent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !prominent { Text(L10n.text(label).uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            ProgrammeSummary(event: event, clockFormat: clockFormat, prominent: prominent)
        }
    }
}

struct ProgrammeSummary: View {
    let event: Programme
    let clockFormat: ClockFormat
    var prominent = true
    var showsDate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsDate { Text(event.startDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L10n.language.locale))).font(.caption) }
            if !prominent { timeRange }
            Text(event.title ?? L10n.text("programmeUntitled"))
                .font(.system(size: prominent ? 19 : 16, weight: .bold))
            if let subtitle = event.subtitle, !subtitle.isEmpty, subtitle != event.title {
                Text(subtitle).font(.system(size: 14)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            }
            if prominent { timeRange.padding(.top, 3) }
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
    let api: API?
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
            if connected, let api {
                RunningRecordingButton(api: api, target: .programme(current))
                    .buttonStyle(WorkspaceButtonStyle(expands: expands))
            }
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
                if let api, let uuid = current.dvrUuid {
                    RecordingExtensionControl(api: api, uuid: uuid, event: current,
                                              stop: recorder.entries[key]?.stop_real,
                                              didExtend: refreshProgramme)
                        .id(uuid).id(ObjectIdentifier(api))
                        .disabled(!connected || busy)
                }
                if !compact { Text(L10n.text("recordingActive")).font(.caption).foregroundStyle(.secondary) }
            } else if restart {
                startControls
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
                startControls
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

    private var startControls: some View {
        HStack(spacing: 6) {
            recordingButton()
            RecordingOptionsButton(request: optionsRequest) {
                Label(L10n.text("recordingOptionsAction"), systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
            }
            .buttonStyle(WorkspaceButtonStyle())
            .help(L10n.text("recordingOptionsAction"))
        }
    }

    private var optionsRequest: RecordingOptionsView.Request? {
        guard connected, recorder.canRecord(event), let api, !api.connection.isRemote else { return nil }
        return .init(api: api, target: .programme(title: event.title ?? L10n.text("globalSearchUntitledProgramme"),
                                                 channel: event.channelName, startsNow: true)) { options, _ in
            guard await recorder.record(event, options: options, expectedAPI: api) else {
                throw recorder.errors[key] ?? AppError.message("recordingChanged")
            }
            refreshProgramme()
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

    private func recordingButton(tint: Color = Color(nsColor: WorkspacePalette.programmeLive)) -> some View {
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
                RecordingStartLabel(title: title)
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

struct RecordingStartLabel: View {
    let title: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let red = Color(nsColor: WorkspacePalette.programmeLive)
        Label {
            Text(title).foregroundStyle(colorScheme == .dark ? Color.white : red)
        } icon: {
            Image(systemName: "record.circle").foregroundStyle(red)
        }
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
