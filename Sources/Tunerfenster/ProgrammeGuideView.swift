import SwiftUI

struct ProgrammeGuideView: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage("guideTimelineZoomV2") private var guideZoom = 1.0
    @ObservedObject var monitor: Monitor
    @StateObject private var model = ProgrammeGuideModel()
    var refreshTrigger: UUID = UUID()
    var guideServerID: String
    var liveStream: ServerFleet.GuideStream? = nil
    var hasLiveStream = false
    var playChannel: (Channel) -> Void = { _ in }
    var liveTile: AnyView? = nil
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var lastObservedDay = Calendar.current.startOfDay(for: Date())
    @State private var channel = ""
    @State private var tag = ""
    @State private var search = ""
    @State private var nowOnly = false
    @State private var selectedID: Int?
    @State private var liveProgramme: GuideSelectedProgramme?
    @State private var liveSelected = false
    @State private var followsLiveProgramme = false
    @State private var filterError: String?
    @State private var refreshID = UUID()
    @State private var navigation = GuideNavigation(target: Date(), isToday: true)

    private var query: GuideQuery { GuideQuery(day: day, channel: channel, tag: tag, title: search, nowOnly: nowOnly) }
    private var selected: GuideSelectedProgramme? {
        GuideSelectedProgramme.resolve(selectedID: selectedID, live: liveProgramme, liveSelected: liveSelected,
                                       guideServerID: guideServerID, events: model.events, channelNames: channelNames)
    }
    private var channelNames: [String: String] { Dictionary(model.channels.map { ($0.uuid, $0.name) }, uniquingKeysWith: { first, _ in first }) }
    private var timeline: GuideTimeline { model.timeline(for: nowOnly ? Date() : day) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GuideFilterLayout {
                searchField
                nowToggle
                channelPicker
                groupPicker
                refreshAndCount
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            dateControls
            if let filterError { Text(filterError).foregroundStyle(.secondary).font(.caption) }
            if let error = model.error {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(ThemeColors.warning)
            }
            GuideLiveSplitView(timeline: { timelinePanel },
                               details: { programmeDetails.guidePanel() },
                               video: liveTile)
        }
        .padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: refreshTrigger) { _, _ in refreshGuide() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            updateClock(afterWake: true)
        }
        .onChange(of: query) { previous, current in
            if current.nowOnly && !previous.nowOnly {
                let today = Calendar.current.startOfDay(for: Date())
                day = today
                navigation = GuideNavigation(target: today, isToday: true)
            } else if previous.day == current.day && Calendar.current.isDateInToday(current.day) {
                navigation = GuideNavigation(target: current.day, isToday: true)
            }
        }
        .task(id: "\(monitor.connection.address)|\(monitor.connection.username)|\(monitor.connected)|\(refreshID)") {
            guard monitor.connected, let api = monitor.programmeAPI else { return }
            while !Task.isCancelled {
                await model.refreshRecordingIndex(api: api)
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
        .task(id: [guideServerID, liveStream?.serverID ?? "", liveStream?.channel.uuid ?? "",
                   liveStream?.monitor.connection.address ?? "", liveStream?.monitor.connection.username ?? "",
                   String(liveStream?.monitor.connected ?? false), language.language.rawValue]) {
            guard let stream = liveStream else {
                followsLiveProgramme = false
                return
            }
            followsLiveProgramme = true
            guard stream.monitor.connected, let api = stream.monitor.programmeAPI else { return }
            while !Task.isCancelled && followsLiveProgramme {
                do {
                    let schedule = try await api.programmeSchedule(channelID: stream.channel.uuid, language: language.language)
                    guard !Task.isCancelled, followsLiveProgramme else { return }
                    if let event = schedule.current(at: Date()) {
                        liveProgramme = GuideSelectedProgramme(event: event, serverID: stream.serverID, channelName: stream.channel.name)
                        if stream.serverID == guideServerID { selectedID = event.id; liveSelected = false }
                        else { selectedID = nil; liveSelected = true }
                    } else if let previous = liveProgramme, previous.event.stop <= Date().timeIntervalSince1970 {
                        liveProgramme = nil; selectedID = nil; liveSelected = false
                    }
                } catch { /* Keep the last selection on a temporary failure. */ }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: "\(nowOnly)|\(day.timeIntervalSince1970)") {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                updateClock(afterWake: false)
            }
        }
        .task(id: guideServerID + "|" + monitor.connection.address + "|" + monitor.connection.username + "|\(monitor.connected)") {
            guard monitor.connected, let api = monitor.programmeAPI else { return }
            do {
                try await model.loadFilters(api: api)
                guard !Task.isCancelled else { return }
                tag = GuideGroupPreferences.selected(serverID: guideServerID, tags: model.tags)
                filterError = nil
            }
            catch { filterError = error.localizedDescription }
        }
        .task(id: "\(guideServerID)|\(monitor.connection.address)|\(monitor.connection.username)|\(monitor.connected)|\(language.language.rawValue)|\(query.day.timeIntervalSince1970)|\(query.channel)|\(query.tag)|\(query.title)|\(query.nowOnly)|\(refreshID)") {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard monitor.connected, let api = monitor.programmeAPI else { return }
            repeat {
                await model.load(api: api, query: query, language: language.language,
                                 identity: guideServerID + "|" + monitor.connection.address + "|" + monitor.connection.username,
                                 refreshID: refreshID)
                guard model.error != nil, !Task.isCancelled else { break }
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
            } while !Task.isCancelled && monitor.connected
        }
    }

    private var timelinePanel: some View {
        GuideAppKitTimelineView(timeline: timeline, monitor: monitor, selectedID: Binding(
            get: { selectedID }, set: { selectedID = $0; liveSelected = false; followsLiveProgramme = false }),
            dataReady: model.loadedQuery == query && model.completedRefreshID == refreshID && !model.loading,
            navigation: navigation, hasLiveStream: hasLiveStream,
            recordingIndex: model.recordingIndex, zoomScale: guideZoom, playChannel: playChannel).guidePanel()
    }

    private var programmeDetails: some View {
        ScrollView {
            if let selection = selected {
                let event = selection.event
                let sourceMonitor = selection.serverID == guideServerID ? monitor :
                    (liveStream?.serverID == selection.serverID ? liveStream?.monitor : nil)
                let sourceChannel = selection.serverID == guideServerID ?
                    model.channels.first { $0.uuid == event.channelUuid } :
                    (liveStream?.serverID == selection.serverID ? liveStream?.channel : nil)
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(L10n.text("programmeFor", selection.channelName))
                            .font(.headline).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let sourceMonitor, let sourceChannel {
                            GuideProgrammeLogo(monitor: sourceMonitor, channel: sourceChannel)
                        }
                    }
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        VStack(alignment: .leading, spacing: 16) {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    if event.isCurrent(at: context.date) {
                                        Text(L10n.text("programmeNow")).font(.subheadline.weight(.semibold))
                                    } else {
                                        Text(event.startDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(language.language.locale)))
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    Spacer(minLength: 8)
                                    Text(L10n.time(event.startDate, seconds: false, format: clockFormat) + " – " + L10n.time(event.stopDate, seconds: false, format: clockFormat))
                                        .font(.caption).foregroundStyle(ThemeColors.detailSecondary).monospacedDigit()
                                }
                                Text(event.title ?? L10n.text("programmeUntitled"))
                                    .font(.title2.weight(.semibold)).textSelection(.enabled)
                                if let subtitle = event.subtitle, !subtitle.isEmpty, subtitle != event.title {
                                    Text(subtitle).font(.callout).foregroundStyle(ThemeColors.detailSecondary).textSelection(.enabled)
                                }
                            }
                            if event.isCurrent(at: context.date), let sourceMonitor {
                                ProgressView(value: event.progress(at: context.date))
                                    .accessibilityLabel(L10n.text("programmeProgress"))
                                ProgrammeRecordingControls(recorder: sourceMonitor.recorder, event: event,
                                                           connected: sourceMonitor.connected,
                                                           startedAt: sourceMonitor.recordingStartedAt(for: event)) {
                                    refreshID = UUID()
                                }
                            } else if event.stop > context.date.timeIntervalSince1970 {
                                futureRecordingControls(event, selection: selection, sourceMonitor: sourceMonitor)
                            } else if event.hasRecording {
                                Label(L10n.text("guideScheduled"), systemImage: "record.circle")
                            }
                        }
                    }
                    if let detail = event.details { Text(detail).font(.callout).lineSpacing(3).textSelection(.enabled) }
                    if let error = model.actionError { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
            } else {
                Text(L10n.text("guideSelectProgramme"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
    }

    @ViewBuilder private func futureRecordingControls(_ event: Programme, selection: GuideSelectedProgramme,
                                                      sourceMonitor: Monitor?) -> some View {
        if event.hasRecording || (selection.serverID == guideServerID &&
                                  GuideRecordingIndex.status(for: event, index: model.recordingIndex) == .scheduled) {
            Label(L10n.text("guideScheduled"), systemImage: "record.circle")
        } else {
            Button {
                guard let api = sourceMonitor?.programmeAPI else { return }
                Task {
                    if let updated = await model.schedule(event, api: api, language: language.language,
                                                          updateLoadedEvents: selection.serverID == guideServerID),
                       liveProgramme?.serverID == selection.serverID, liveProgramme?.event.id == event.id {
                        liveProgramme = GuideSelectedProgramme(event: updated, serverID: selection.serverID,
                                                              channelName: selection.channelName)
                    }
                    if selection.serverID == guideServerID { await model.refreshRecordingIndex(api: api) }
                }
            } label: {
                Label(L10n.text("guideRecord"), systemImage: "record.circle")
            }
            .buttonStyle(RecordingButtonStyle(color: ThemeColors.recording))
            .disabled(model.pending.contains(event.id) || sourceMonitor?.programmeAPI == nil || sourceMonitor?.connected != true)
        }
    }

    private var searchField: some View {
        TextField(L10n.text("guideSearch"), text: $search)
            .textFieldStyle(.roundedBorder).frame(width: 200)
    }

    private var nowToggle: some View {
        Toggle(L10n.text("guideNow"), isOn: $nowOnly).toggleStyle(.button)
    }

    private var dateControls: some View {
        HStack(spacing: 6) {
            Button { changeDay(by: -1) } label: { GuideDayNavigationIcon(symbol: "chevron.left") }
                .buttonStyle(.plain)
                .help(L10n.text("guidePreviousDay"))
                .accessibilityLabel(L10n.text("guidePreviousDay"))
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(0..<8, id: \.self) { offset in
                        let date = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                        let selected = Calendar.current.isDate(day, inSameDayAs: date) && !nowOnly
                        let fullDate = date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(language.language.locale))
                        let accessibilityLabel = offset == 0 ? L10n.text("guideToday") + ", " + fullDate : fullDate
                        Button {
                            navigate(to: date)
                        } label: {
                            GuideDayCalendarIcon(day: Calendar.current.component(.day, from: date), selected: selected, isToday: offset == 0)
                        }
                        .accessibilityLabel(accessibilityLabel)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(accessibilityLabel)
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden).frame(maxWidth: 346).frame(height: 44)
            Button { changeDay(by: 1) } label: { GuideDayNavigationIcon(symbol: "chevron.right") }
                .buttonStyle(.plain)
                .help(L10n.text("guideNextDay"))
                .accessibilityLabel(L10n.text("guideNextDay"))
            Spacer(minLength: 8)
            DatePicker(L10n.text("guideDay"), selection: Binding(get: { day }, set: { navigate(to: $0) }), displayedComponents: .date)
                .labelsHidden().frame(width: 125)
            Button { guideZoom = GuideTimelineZoom.step(guideZoom, by: -1) } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .disabled(GuideTimelineZoom.normalized(guideZoom) <= GuideTimelineZoom.levels[0])
            .help(L10n.text("guideZoomOut"))
            .accessibilityLabel(L10n.text("guideZoomOut"))
            Text(GuideTimelineZoom.normalized(guideZoom).formatted(.percent.precision(.fractionLength(0)).locale(language.language.locale)))
                .font(.caption.monospacedDigit()).frame(width: 50)
            Button { guideZoom = GuideTimelineZoom.step(guideZoom, by: 1) } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .disabled(GuideTimelineZoom.normalized(guideZoom) >= (GuideTimelineZoom.levels.last ?? 1))
            .help(L10n.text("guideZoomIn"))
            .accessibilityLabel(L10n.text("guideZoomIn"))
        }
    }

    private func navigate(to date: Date) {
        let target = Calendar.current.startOfDay(for: date)
        nowOnly = false
        day = target
        navigation = GuideNavigation(target: target, isToday: Calendar.current.isDateInToday(target))
    }

    private func updateClock(afterWake: Bool, now: Date = Date()) {
        let update = GuideClockUpdate(day: day, previouslyObserved: lastObservedDay, now: now,
                                      nowOnly: nowOnly, afterWake: afterWake, connected: monitor.connected)
        lastObservedDay = Calendar.current.startOfDay(for: now)
        if update.day != day {
            // Keep the now-only filter when its day advances.
            day = update.day
        }
        if update.repositionToNow {
            navigation = GuideNavigation(target: update.day, isToday: true)
        }
        if update.refresh { refreshID = UUID() }
    }

    private func changeDay(by offset: Int) {
        guard let target = Calendar.current.date(byAdding: .day, value: offset, to: day) else { return }
        navigate(to: target)
    }

    private var channelPicker: some View {
        Picker(L10n.text("guideChannel"), selection: $channel) {
            Text(L10n.text("guideAllChannels")).tag("")
            ForEach(model.channels, id: \.uuid) { item in Text(item.name).tag(item.uuid) }
        }.frame(width: 220)
    }

    private var groupPicker: some View {
        Picker(L10n.text("guideGroup"), selection: Binding(get: { tag }, set: { value in
            tag = value
            GuideGroupPreferences.save(value, serverID: guideServerID)
        })) {
            ForEach(model.tags.filter(\.isFavorites)) { item in Text(item.val).tag(item.key) }
            Text(L10n.text("guideAllGroups")).tag("")
            ForEach(model.tags.filter { !$0.isFavorites }) { item in Text(item.val).tag(item.key) }
        }.frame(width: 180)
    }

    private func refreshGuide() {
        if Calendar.current.isDateInToday(day) {
            navigation = GuideNavigation(target: day, isToday: true)
        }
        refreshID = UUID()
    }

    private var refreshAndCount: some View {
        HStack(spacing: 8) {
            Button(action: refreshGuide) { Image(systemName: "arrow.clockwise") }
                .help(L10n.text("refresh"))
            Text(L10n.text("guideCount", String(model.events.filter { query.includes($0) }.count)))
                .font(.caption).foregroundStyle(.secondary).fixedSize()
            if model.loading { ProgressView().controlSize(.small) }
        }
    }
}

private struct GuideProgrammeLogo: View {
    @ObservedObject var monitor: Monitor
    let channel: Channel
    @State private var logo: (key: String, image: NSImage)?

    private var logoKey: String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username, channel.uuid,
         channel.icon_public_url ?? "", String(monitor.channelIconRevision), monitor.connected ? "online" : "offline"]
            .joined(separator: "\n")
    }

    var body: some View {
        ZStack {
            if let logo, logo.key == logoKey {
                ChannelLogoArtwork(image: logo.image)
                    .frame(width: 84, height: 50).offset(y: 10)
                    .accessibilityLabel(L10n.text("channelLogo", channel.name))
            }
        }
        .frame(width: 84, height: 34)
        .task(id: logoKey) {
            let key = logoKey
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            logo = image.map { (key, $0) }
        }
    }
}

private struct GuideDayCalendarIcon: View {
    let day: Int
    let selected: Bool
    let isToday: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    private let todayColor = Color(red: 0.78, green: 0.48, blue: 0.16)
    private let calendarRed = Color(red: 0.72, green: 0.29, blue: 0.27)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: [.white.opacity(colorScheme == .dark ? 0.16 : 0.50),
                                              .black.opacity(colorScheme == .dark ? 0.16 : 0.12)],
                                     startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 4)
                .fill(selected ? Color.accentColor.opacity(0.10) : isToday ? todayColor.opacity(0.15) : Color.primary.opacity(hovered ? 0.06 : 0))
            VStack(spacing: 0) {
                Rectangle().fill(LinearGradient(colors: [selected ? Color.accentColor : isToday ? todayColor : calendarRed,
                                                       (selected ? Color.accentColor : isToday ? todayColor : calendarRed).opacity(0.78)],
                                              startPoint: .top, endPoint: .bottom)).frame(height: 8)
                Text(String(day)).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.clipShape(RoundedRectangle(cornerRadius: 4))
            HStack(spacing: 12) {
                Capsule().fill(Color.primary.opacity(0.72)).frame(width: 2, height: 6)
                Capsule().fill(Color.primary.opacity(0.72)).frame(width: 2, height: 6)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 1)
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(selected ? Color.accentColor : isToday ? todayColor.opacity(0.75) : Color.secondary.opacity(0.45), lineWidth: selected ? 1.2 : 0.8)
            if isToday && selected {
                Circle().fill(todayColor).frame(width: 4, height: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(3)
            }
        }
        .frame(width: 34, height: 38)
        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
        .frame(width: 38, height: 42)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityHidden(true)
    }
}

private struct GuideDayNavigationIcon: View {
    let symbol: String
    @State private var hovered = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(hovered ? Color.primary : Color.secondary)
            .frame(width: 26, height: 38)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(hovered ? 0.08 : 0)))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .accessibilityHidden(true)
    }
}

struct GuideLiveLayout {
    static let aspect: CGFloat = 16 / 9
    static let divider: CGFloat = 11
    // The tuner header and reception row are outside the video surface.
    static let tileChrome: CGFloat = 28 + 24
    private let maximumWidth: CGFloat
    let sidebarWidth: CGFloat
    let timelineWidth: CGFloat
    let videoHeight: CGFloat
    let detailsHeight: CGFloat
    let columnGap: CGFloat
    let rowGap: CGFloat

    init(size: CGSize, preferredWidth: CGFloat, showsVideo: Bool) {
        let width = max(0, size.width), height = max(0, size.height)
        columnGap = min(Self.divider, width)
        rowGap = showsVideo ? min(Self.divider, height) : 0
        let availableWidth = max(0, width - columnGap - min(260, width / 2))
        let availableVideoWidth = max(0, height - rowGap - min(100, height / 2) - Self.tileChrome) * Self.aspect
        maximumWidth = showsVideo ? min(availableWidth, availableVideoWidth) : availableWidth
        let minimumWidth = min(220, maximumWidth)
        let preferred = preferredWidth.isFinite ? preferredWidth : 360
        sidebarWidth = min(maximumWidth, max(minimumWidth, preferred))
        timelineWidth = max(0, width - columnGap - sidebarWidth)
        videoHeight = showsVideo ? min(height - rowGap, sidebarWidth / Self.aspect + Self.tileChrome) : 0
        detailsHeight = max(0, height - rowGap - videoHeight)
    }

    func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(maximumWidth, max(min(220, maximumWidth), width))
    }
}

private extension View {
    func guidePanel() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { DetailPanelBackground() }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}
