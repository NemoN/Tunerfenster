import SwiftUI

extension Playback {
    func programmeTime(now: Date) -> Date {
        guard !watchingLive, let position = timeshiftPosition else { return now }
        return now.addingTimeInterval(min(0, position - ProcessInfo.processInfo.systemUptime))
    }
}

struct PlayerGuideButton: View {
    @ObservedObject var monitor: Monitor
    let channel: Channel
    let player: Playback
    var visibility: PlaybackControlsVisibility? = nil
    var external: Binding<Bool>? = nil
    @State private var showing = false
    private var open: Binding<Bool> { external ?? $showing }

    var body: some View {
        Button { open.wrappedValue.toggle() } label: {
            Image(systemName: "calendar.day.timeline.left").frame(width: 24, height: 24)
        }
        .help(L10n.text("daySchedule"))
        .accessibilityLabel(L10n.text("daySchedule"))
        .onChange(of: open.wrappedValue) { _, value in visibility?.interact(value) }
        .popover(isPresented: open) {
            if let api = monitor.programmeAPI, monitor.connected {
                PlayerGuide(monitor: monitor, channel: channel, player: player, api: api,
                            day: player.programmeTime(now: Date()))
                    .id(channel.uuid).id(ObjectIdentifier(api))
                    .frame(width: 460, height: 520).modifier(WorkspacePopover())
                    .playbackPanel(presentation: open)
            } else { Text(L10n.text("managementDisconnected")).padding() }
        }
    }
}

private struct ChannelActions: ViewModifier {
    @ObservedObject var monitor: Monitor
    let channel: Channel
    @State private var showGuide = false

    func body(content: Content) -> some View {
        content.contextMenu {
            Button { showGuide = true } label: {
                Label(L10n.text("daySchedule"), systemImage: "calendar.day.timeline.left")
            }.disabled(!monitor.connected)
            NewTVWindowButton(monitor: monitor, channel: channel)
        }
        .popover(isPresented: $showGuide) {
            if let api = monitor.programmeAPI, monitor.connected {
                PlayerGuide(monitor: monitor, channel: channel, player: nil, api: api, day: Date())
                    .id(channel.uuid).id(ObjectIdentifier(api))
                    .frame(width: 460, height: 520).modifier(WorkspacePopover())
                    .playbackPanel(presentation: $showGuide)
            } else { Text(L10n.text("managementDisconnected")).padding() }
        }
    }
}

extension View {
    func channelActions(monitor: Monitor, channel: Channel) -> some View {
        modifier(ChannelActions(monitor: monitor, channel: channel))
    }
}

struct ScheduleDay: Identifiable {
    let id: Date
    let events: [Programme]

    static func sections(_ events: [Programme], starting day: Date, calendar: Calendar = .current) -> [Self] {
        let start = calendar.startOfDay(for: day)
        let groups = Dictionary(grouping: events) { max(start, calendar.startOfDay(for: $0.startDate)) }
        return groups.keys.sorted().map { key in
            Self(id: key, events: groups[key, default: []].sorted { ($0.start, $0.id) < ($1.start, $1.id) })
        }
    }
}

private struct PlayerGuide: View {
    @Environment(\.workspaceAccent) private var accent
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var monitor: Monitor
    let channel: Channel
    let player: Playback?
    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @State private var compactOverride: Bool?
    @State private var days = [ScheduleDay]()
    private var compact: Bool { compactOverride ?? (listStyle == .compact) }
    let api: API
    @State var day: Date
    @State private var selection: Int?
    @State private var cancellation: Programme?
    @State private var refresh = UUID()
    @StateObject private var model = ProgrammeGuideModel()
    @AppStorage(ClockFormat.preferenceKey) private var format = ClockFormat.twentyFourHour
    @ObservedObject private var language = LanguageStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(channel.name).font(.headline).lineLimit(1)
                Spacer()
                Button { compactOverride = !compact } label: {
                    Image(systemName: compact ? "rectangle.grid.1x2" : "rectangle.grid.1x3")
                }.help(L10n.text(compact ? "guideStandardRows" : "guideCompactRows"))
            }
            HStack {
                Button(L10n.text("guideToday")) { day = Date() }
                Button(L10n.text("nextDay")) { day = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date() }
                DatePicker(L10n.text("daySchedule"), selection: $day, displayedComponents: .date).labelsHidden()
                Spacer()
                Button { refresh = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .help(L10n.text("retryProgramme"))
            }
            .buttonStyle(WorkspaceButtonStyle(compact: true))
            if model.loading { ProgressView() }
            if let error = model.error ?? model.actionError {
                Text(error.localizedDescription).foregroundStyle(ThemeColors.warning)
            }
            if model.events.isEmpty && !model.loading { Text(L10n.text("emptyDay")).foregroundStyle(.secondary) }
            ScrollViewReader { proxy in
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 10)) { tick in
                        let position = player?.programmeTime(now: tick.date) ?? tick.date
                        LazyVStack(alignment: .leading, spacing: 5, pinnedViews: .sectionHeaders) {
                            ForEach(days) { section in
                                Section {
                                    ForEach(section.events) { event in
                                        scheduleRow(event, position: position, now: tick.date).id(event.id)
                                    }
                                } header: {
                                    Text(section.id.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(language.language.locale)))
                                        .font(.headline).padding(.vertical, 7)
                                        .frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
                                }
                            }
                        }
                    }
                }
                .onChange(of: days.first?.id) { _, _ in
                    let date = player?.programmeTime(now: Date()) ?? Date()
                    if let id = model.events.first(where: { $0.isCurrent(at: date) })?.id ?? days.first?.events.first?.id {
                        proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: 0.1))
                    }
                }
            }
        }
        .padding()
        .background(Color(nsColor: WorkspacePalette.panel))
        .onExitCommand { dismiss() }
        .task(id: "\(day.timeIntervalSince1970)-\(refresh)-\(language.language.rawValue)") {
            selection = nil
            days = []
            let query = GuideQuery(day: day, channel: channel.uuid, dayCount: 7)
            await model.load(api: api, query: query, language: language.language, refreshID: refresh, archive: .shared)
            guard !Task.isCancelled, model.loadedQuery == query else { return }
            days = ScheduleDay.sections(model.events, starting: day)
            if !api.connection.isRemote { await model.refreshRecordingIndex(api: api) }
        }
        .alert(L10n.text("cancelPlannedConfirm"), isPresented: Binding(get: { cancellation != nil },
              set: { if !$0 { cancellation = nil } }), presenting: cancellation) { event in
            Button(L10n.text("cancelPlannedAction"), role: .destructive) { change(event, cancel: true) }
            Button(L10n.text("cancel"), role: .cancel) {}
        } message: { event in Text(event.title ?? channel.name) }
    }

    private func scheduleRow(_ event: Programme, position: Date, now: Date) -> some View {
        let active = event.isCurrent(at: position)
        return VStack(alignment: .leading, spacing: 6) {
            Button { selection = selection == event.id ? nil : event.id } label: {
                HStack(alignment: .top, spacing: 9) {
                    Text(L10n.time(event.startDate, seconds: false, format: format))
                        .font(compact ? .callout : .title3.weight(.medium)).monospacedDigit()
                        .frame(width: format == .twelveHour ? 92 : 56, alignment: .leading)
                    if !compact && !event.imageReferences.isEmpty {
                        ProgrammeThumbnail(api: api, references: event.imageReferences, width: 82)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title ?? L10n.text("programmeUntitled"))
                            .fontWeight(active || !compact ? .semibold : .regular).lineLimit(compact ? 1 : 2)
                        if !compact && selection != event.id, let summary = event.subtitle ?? event.details {
                            Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if event.hasRecording { Image(systemName: "record.circle").foregroundStyle(ThemeColors.recording) }
                    Image(systemName: active ? "play.fill" : selection == event.id ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if active { ProgressView(value: event.progress(at: position)) }
            if selection == event.id { detail(event, now: now) }
        }
        .padding(.horizontal, 7).padding(.vertical, compact ? 4 : 8)
        .background(active ? Color(nsColor: accent.workspace.selection) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private func detail(_ event: Programme, now: Date) -> some View {
        let target = GuideSelectedProgramme(event: event, serverID: monitor.profileID, channelName: channel.name)
        return VStack(alignment: .leading, spacing: 8) {
            ProgrammeSummary(event: event, clockFormat: format, prominent: true)
            if event.startDate > now {
                ProgrammeReminderButton(reminder: ProgrammeReminder(serverID: monitor.profileID, event: event, channel: channel.name))
            }
            if !api.connection.isRemote && event.stopDate > now {
                GuideAutoTimerControls(selection: target, api: api, channel: channel, cachedOptions: nil,
                                       timeZone: monitor.timerZone, guideIndex: model.recordingIndex, usesGuideIndex: true,
                                       refreshID: refresh, didChange: { refresh = UUID() }) {
                    let status = GuideRecordingIndex.status(for: event, index: model.recordingIndex)
                    let planned = status == .scheduled || (status == nil && event.hasRecording)
                    if status == .recording || event.recordingIsRunning {
                        Label(L10n.text("recordingInProgress"), systemImage: "record.circle")
                    } else {
                        Button(L10n.text(planned ? "cancelPlannedAction" : "guideRecord")) {
                            if planned { cancellation = event } else { change(event, cancel: false) }
                        }.disabled(model.pending.contains(event.id))
                    }
                }
            }
            ProgrammeArtwork(api: api, references: compact ? [] : event.imageReferences, detail: event.details)
        }
    }

    private func change(_ event: Programme, cancel: Bool) {
        Task {
            guard monitor.programmeAPI === api else { return }
            if cancel { _ = await model.cancelSchedule(event, api: api) }
            else { _ = await model.schedule(event, api: api, language: language.language) }
            await model.refreshRecordingIndex(api: api)
            monitor.updateProgramme(force: true)
            monitor.guideRefreshID = UUID()
        }
    }
}
