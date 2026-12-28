import SwiftUI

struct ProgrammeGuideView: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage("guideTimelineZoomV2") private var guideZoom = 1.0
    @AppStorage("guideCompactRows") private var compactRows = false
    private struct PreviewRequest: Identifiable {
        let event: Programme
        let channel: String
        let api: API?
        var id: Int { event.id }
    }
    @State private var preview: PreviewRequest?
    @ObservedObject var monitor: Monitor
    @ObservedObject var session: GuideSession
    @StateObject private var model = ProgrammeGuideModel()
    var refreshTrigger: UUID = UUID()
    var guideServerID: String
    var timeZoneForServer: (String) -> TimeZone
    var compact = false
    var iconFilters = false
    var liveStream: ServerFleet.GuideStream? = nil
    var hasLiveStream = false
    var playChannel: (Channel) -> Void = { _ in }
    var liveTile: AnyView? = nil
    private var day: Date { get { session.day } nonmutating set { session.day = newValue } }
    private var lastObservedDay: Date { get { session.lastObservedDay } nonmutating set { session.lastObservedDay = newValue } }
    private var channel: String { get { session.channel } nonmutating set { session.channel = newValue } }
    private var tag: String { get { session.tag } nonmutating set { session.tag = newValue } }
    private var search: String { get { session.search } nonmutating set { session.search = newValue } }
    private var nowOnly: Bool { get { session.nowOnly } nonmutating set { session.nowOnly = newValue } }
    private var selectedID: Int? { get { session.selectedID } nonmutating set { session.selectedID = newValue } }
    @State private var liveProgramme: GuideSelectedProgramme?
    @State private var liveSelected = false
    @State private var followsLiveProgramme = false
    private struct Cancellation {
        let selection: GuideSelectedProgramme
        let api: API
    }
    @State private var cancellation: Cancellation?
    @State private var confirmingCancellation = false
    @State private var showsAlternativeAirings = false
    @State private var filterError: AppError?
    @State private var refreshID = UUID()
    private var navigation: GuideNavigation { get { session.navigation } nonmutating set { session.navigation = newValue } }

    private var groups: [GuideTag] { monitor.channelLibrary.tags + model.tags }

    private var visibleChannels: [Channel] {
        let catalog = model.channels.isEmpty ? monitor.channels : model.channels
        let rows = catalog.map(TVChannelRow.init)
        return monitor.channelLibrary.sorted(rows, group: tag).map(\.channel)
    }

    private var query: GuideQuery {
        let library = monitor.channelLibrary
        let restricted = tag.hasPrefix("local-") || !library.hidden.isEmpty || library.preferHD
        return GuideQuery(day: day, channel: channel, tag: tag, title: search, nowOnly: nowOnly,
                          localChannels: restricted ? Set(visibleChannels.map(\.uuid)) : nil)
    }
    private var selected: GuideSelectedProgramme? {
        GuideSelectedProgramme.resolve(selectedID: selectedID, live: liveProgramme, liveSelected: liveSelected,
                                       guideServerID: guideServerID, events: model.events, channelNames: channelNames)
    }
    private var channelNames: [String: String] { Dictionary(model.channels.map { ($0.uuid, $0.name) }, uniquingKeysWith: { first, _ in first }) }
    private var timeline: GuideTimeline { model.timeline(for: nowOnly ? Date() : day).sorted(by: monitor.channelLibrary) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceHeaderRow(spacing: compact ? 7 : 10) {
                WorkspaceSearch(title: L10n.text("guideSearch"), text: $session.search)
                channelPicker
                ChannelGroupFilters(tags: groups, group: groupBinding, compact: compact, groupIconOnly: iconFilters)
                Spacer(minLength: 2)
                refreshAndCount
            }
            dateControls
            VStack(alignment: .leading, spacing: 9) {
                if let filterError { Text(filterError.localizedDescription).foregroundStyle(.secondary).font(.caption) }
                if let error = model.error {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(ThemeColors.warning)
                }
                GuideLiveSplitView(timeline: { timelinePanel },
                                   details: { programmeDetails.clipShape(RoundedRectangle(cornerRadius: 8)) },
                                   video: liveTile, showsDetails: selected != nil)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $preview) { request in
            GuideQuickLook(event: request.event, channelName: request.channel, clockFormat: clockFormat, api: request.api)
        }
        .confirmationDialog(L10n.text("cancelPlannedConfirm"), isPresented: $confirmingCancellation, presenting: cancellation) { request in
            Button(L10n.text("cancelPlannedAction"), role: .destructive) {
                Task { await changeSchedule(request.selection, api: request.api, cancel: true) }
            }
            Button(L10n.text("cancel"), role: .cancel) {}
        } message: { request in Text(request.selection.event.title ?? L10n.text("programmeUntitled")) }
        .onAppear {
            if !Calendar.current.isDateInToday(lastObservedDay) { updateClock(afterWake: false) }
        }
        .onChange(of: refreshTrigger) { _, _ in refreshGuide() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            updateClock(afterWake: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if !Calendar.current.isDateInToday(lastObservedDay) { updateClock(afterWake: false) }
        }
        .onChange(of: query) { previous, current in
            if current.nowOnly && !previous.nowOnly {
                let today = Calendar.current.startOfDay(for: Date())
                day = today
                navigation = GuideNavigation(target: today, isToday: true)
            } else if (previous.tag != current.tag || previous.channel != current.channel || previous.title != current.title) && Calendar.current.isDateInToday(current.day) {
                navigation = GuideNavigation(target: current.day, isToday: true)
            }
        }
        .task(id: "\(monitor.connection.address)|\(monitor.connection.username)|\(monitor.connected)|\(refreshID)") {
            guard monitor.connected, !monitor.connection.isRemote, let api = monitor.programmeAPI else { return }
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
            guard !session.manualSelection else { return }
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
                tag = GuideGroupPreferences.selected(serverID: guideServerID, tags: groups)
                filterError = nil
            } catch {
                guard !Task.isCancelled else { return }
                filterError = error is URLError ? .message("managementDisconnected") : .wrapping(error)
            }
        }
        .onChange(of: monitor.channelLibrary) { _, _ in
            if tag.hasPrefix("local-") && !groups.contains(where: { $0.key == tag }) { tag = "" }
            if !channel.isEmpty && !visibleChannels.contains(where: { $0.uuid == channel }) { channel = "" }
            refreshID = UUID()
        }
        .task(id: "\(guideServerID)|\(monitor.connection.address)|\(monitor.connection.username)|\(monitor.connected)|\(language.language.rawValue)|\(query.day.timeIntervalSince1970)|\(query.channel)|\(query.tag)|\(query.title)|\(query.nowOnly)|\(refreshID)") {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard monitor.connected, let api = monitor.programmeAPI else { return }
            repeat {
                await model.load(api: api, query: query, language: language.language,
                                 identity: guideServerID + "|" + String(monitor.channelIconRevision) + "|" + monitor.connection.address + "|" + monitor.connection.username,
                                 refreshID: refreshID, archive: .shared)
                if !Task.isCancelled {
                    let reminders = ProgrammeReminders.shared
                    for reminder in reminders.saved.values where reminder.serverID == guideServerID {
                        if let event = model.events.first(where: { $0.id == reminder.eventID && $0.channelUuid == reminder.channelID }) {
                            await reminders.update(event: event, serverID: guideServerID)
                        }
                    }
                }
                guard model.error != nil, !Task.isCancelled else { break }
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
            } while !Task.isCancelled && monitor.connected
        }
    }

    private var timelinePanel: some View {
        GuideAppKitTimelineView(timeline: timeline, monitor: monitor, selectedID: Binding(
            get: { selectedID }, set: { selectedID = $0; liveSelected = false; followsLiveProgramme = false; session.manualSelection = true }),
            dataReady: model.loadedQuery == query && model.completedRefreshID == refreshID && !model.loading,
            navigation: navigation, hasLiveStream: hasLiveStream,
            recordingIndex: model.recordingIndex, zoomScale: guideZoom, playChannel: playChannel,
            compactRows: compactRows, preview: { event in
                preview = PreviewRequest(event: event, channel: channelNames[event.channelUuid] ?? event.channelName ?? "",
                                         api: monitor.connected ? monitor.programmeAPI : nil)
            }).guidePanel()
    }

    private var programmeDetails: some View {
        ProgrammeDetailScrollView {
            if let selection = selected {
                let event = selection.event
                let sourceMonitor = selection.serverID == guideServerID ? monitor :
                    (liveStream?.serverID == selection.serverID ? liveStream?.monitor : nil)
                let sourceChannel = selection.serverID == guideServerID ?
                    model.channels.first { $0.uuid == event.channelUuid } :
                    (liveStream?.serverID == selection.serverID ? liveStream?.channel : nil)
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    let current = event.isCurrent(at: context.date)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            if let sourceMonitor, let sourceChannel, sourceChannel.hasLogoReference {
                                WorkspaceChannelLogo(monitor: sourceMonitor, channel: sourceChannel, nameFallback: true)
                                    .frame(width: 76, height: 32)
                                    .help(selection.channelName)
                            } else { Text(selection.channelName).font(.headline) }
                            Spacer()
                            if current { LiveIndicator() }
                            Button {
                                preview = PreviewRequest(event: event, channel: selection.channelName,
                                                         api: sourceMonitor?.connected == true ? sourceMonitor?.programmeAPI : nil)
                            } label: { Image(systemName: "eye") }
                                .buttonStyle(.borderless)
                                .help(L10n.text("guidePreviewHelp"))
                                .accessibilityLabel(L10n.text("guidePreview"))
                                .accessibilityIdentifier("guidePreview")
                        }
                        ProgrammeHeading(api: sourceMonitor?.connected == true ? sourceMonitor?.programmeAPI : nil,
                                         references: event.imageReferences) {
                            ProgrammeSummary(event: event, clockFormat: clockFormat, showsDate: !current)
                        }
                        if current, sourceMonitor != nil {
                            ProgrammeProgressLine(event: event, date: context.date)
                        }
                        let actions = programmeActions(for: selection, at: context.date, sourceMonitor: sourceMonitor, sourceChannel: sourceChannel)
                        if let sourceMonitor, sourceMonitor.connected, !sourceMonitor.connection.isRemote,
                           let api = sourceMonitor.programmeAPI {
                            let sameServer = selection.serverID == guideServerID
                            let options = sameServer && sourceChannel != nil ? AutoTimerChannelOptions(channels: model.channels, tags: model.tags) : nil
                            GuideAutoTimerControls(selection: selection, api: api, channel: sourceChannel, cachedOptions: options,
                                                   timeZone: timeZoneForServer(selection.serverID), guideIndex: sameServer ? model.recordingIndex : nil, usesGuideIndex: sameServer,
                                                   refreshID: refreshID, didChange: {
                                                       if sameServer { Task { await model.refreshRecordingIndex(api: api) } }
                                                   }) { actions }
                                .id(ObjectIdentifier(api))
                            RecordingDiskSpaceView(api: api)
                            if event.stopDate > context.date && !event.hasRecording {
                                GuideConflictWarning(event: event, api: api, monitor: sourceMonitor, refresh: refreshID)
                                    .id(ObjectIdentifier(api))
                            }
                            GuideLibraryView(event: event, api: api, library: sourceMonitor.recordings, refreshID: refreshID)
                                .id(ObjectIdentifier(api))
                                .id(language.language)
                        } else {
                            GuideFilterLayout { actions }
                        }
                        if let sourceMonitor, sourceMonitor.connected, let api = sourceMonitor.programmeAPI {
                            DisclosureGroup(isExpanded: $showsAlternativeAirings) {
                                if showsAlternativeAirings {
                                    alternativeAirings(for: selection, api: api, at: context.date)
                                }
                            } label: {
                                Text(L10n.text("guideAlternativeAirings")).font(.callout.weight(.semibold))
                            }
                        }
                        if let error = model.actionError { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
                        ProgrammeArtwork(api: sourceMonitor?.connected == true ? sourceMonitor?.programmeAPI : nil,
                                         references: event.imageReferences, detail: event.details, hasHeading: true)
                        if selection.serverID == guideServerID,
                           let next = timeline.rows.first(where: { $0.id == event.channelUuid })?.events.first(where: { $0.start >= event.stop }) {
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.text("guideNextProgramme").uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ProgrammeSummary(event: next, clockFormat: clockFormat, prominent: false)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
            } else {
                Text(L10n.text("guideSelectProgramme"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
    }

    private func alternativeAirings(for selection: GuideSelectedProgramme, api: API, at date: Date) -> some View {
        let sameServer = selection.serverID == guideServerID
        return GuideAlternativeAiringsView(event: selection.event, api: api, language: language.language,
                                          clockFormat: clockFormat, now: date, refreshID: refreshID,
                                          channelNames: sameServer ? channelNames : [:],
                                          recordingIndex: sameServer ? model.recordingIndex : nil, pending: model.pending,
                                          recordingOptions: { airing in
            let target = GuideSelectedProgramme(event: airing, serverID: selection.serverID,
                                                channelName: airing.channelName ?? (sameServer ? channelNames[airing.channelUuid] : nil) ?? "–")
            return optionsRequest(for: target, api: api)
        }) { airing in
            let target = GuideSelectedProgramme(event: airing, serverID: selection.serverID,
                                                channelName: airing.channelName ?? (sameServer ? channelNames[airing.channelUuid] : nil) ?? "–")
            return await changeSchedule(target, api: api, cancel: false)
        }
        .id(selection.event.id)
        .id(ObjectIdentifier(api))
        .id(language.language)
    }

    @ViewBuilder private func programmeActions(for selection: GuideSelectedProgramme, at date: Date,
                                               sourceMonitor: Monitor?, sourceChannel: Channel?) -> some View {
        let event = selection.event
        if event.isCurrent(at: date), let sourceMonitor {
            liveActions(event, selection: selection, sourceMonitor: sourceMonitor, sourceChannel: sourceChannel)
        } else if event.stop > date.timeIntervalSince1970 {
            ProgrammeReminderButton(reminder: ProgrammeReminder(serverID: selection.serverID, event: event, channel: selection.channelName))
                .id("\(selection.serverID)/\(event.id)")
            if sourceMonitor?.connection.isRemote != true {
                futureRecordingControls(event, selection: selection, sourceMonitor: sourceMonitor)
            }
        } else if event.hasRecording {
            Label(L10n.text("guideScheduled"), systemImage: "record.circle")
        }
    }

    @ViewBuilder private func liveActions(_ event: Programme, selection: GuideSelectedProgramme,
                                          sourceMonitor: Monitor, sourceChannel: Channel?) -> some View {
        if selection.serverID == guideServerID, let sourceChannel {
            Button { playChannel(sourceChannel) } label: {
                Label(L10n.text("watchLive"), systemImage: "play.fill")
            }.buttonStyle(WorkspaceButtonStyle(prominent: true, expands: true))
                .disabled(!monitor.connected || monitor.paused || ChannelPlayback.target(channel: sourceChannel, tuners: monitor.tuners, choices: monitor.choices, preferredID: nil) == nil)
        }
        if !sourceMonitor.connection.isRemote {
            ProgrammeRecordingControls(recorder: sourceMonitor.recorder, api: sourceMonitor.programmeAPI,
                                       event: event, connected: sourceMonitor.connected,
                                       startedAt: sourceMonitor.recordingStartedAt(for: event), expands: true) { refreshID = UUID() }
        }
    }

    @ViewBuilder private func futureRecordingControls(_ event: Programme, selection: GuideSelectedProgramme,
                                                      sourceMonitor: Monitor?) -> some View {
        let index = selection.serverID == guideServerID ? model.recordingIndex : nil
        let status = GuideRecordingIndex.status(for: event, index: index)
        let scheduled = status == .scheduled || (index == nil && event.hasRecording && status == nil)
        if status == .recording {
            Label(L10n.text("recordingInProgress"), systemImage: "record.circle")
        } else {
            if scheduled { Label(L10n.text("guideScheduled"), systemImage: "record.circle") }
            Button {
                guard let api = sourceMonitor?.programmeAPI else { return }
                if scheduled {
                    cancellation = Cancellation(selection: selection, api: api)
                    confirmingCancellation = true
                } else { Task { await changeSchedule(selection, api: api, cancel: false) } }
            } label: {
                Label(L10n.text(scheduled ? "cancelPlannedAction" : "guideRecord"), systemImage: scheduled ? "calendar.badge.minus" : "record.circle")
            }
            .buttonStyle(WorkspaceButtonStyle(prominent: !scheduled))
            .disabled(model.pending.contains(event.id) || sourceMonitor?.programmeAPI == nil || sourceMonitor?.connected != true)
            if !scheduled {
                RecordingOptionsButton(request: sourceMonitor?.programmeAPI.flatMap { optionsRequest(for: selection, api: $0) }) {
                    Label(L10n.text("recordingOptionsAction"), systemImage: "slider.horizontal.3")
                }.buttonStyle(WorkspaceButtonStyle())
            }
        }
    }

    private func optionsRequest(for selection: GuideSelectedProgramme, api: API) -> RecordingOptionsView.Request? {
        let event = selection.event
        guard !api.connection.isRemote, !model.pending.contains(event.id), event.stopDate > Date() else { return nil }
        return .init(api: api, target: .programme(title: event.title ?? L10n.text("globalSearchUntitledProgramme"),
                                                 channel: selection.channelName, startsNow: event.isCurrent(at: Date()))) { options, _ in
            let source = selection.serverID == guideServerID ? monitor : liveStream?.serverID == selection.serverID ? liveStream?.monitor : nil
            guard source?.connected == true, source?.programmeAPI === api else { throw AppError.message("recordingChanged") }
            guard await changeSchedule(selection, api: api, cancel: false, options: options) != nil else {
                throw model.actionError ?? AppError.message("recordingProgrammeEnded")
            }
            refreshID = UUID()
        }
    }

    @discardableResult
    private func changeSchedule(_ selection: GuideSelectedProgramme, api: API, cancel: Bool, options: RecordingOptions? = nil) async -> Programme? {
        let sameServer = selection.serverID == guideServerID
        let updated: Programme?
        if cancel {
            updated = await model.cancelSchedule(selection.event, api: api, updateLoadedEvents: sameServer)
        } else {
            updated = await model.schedule(selection.event, api: api, language: language.language, updateLoadedEvents: sameServer, options: options)
        }
        if let updated, liveProgramme?.serverID == selection.serverID, liveProgramme?.event.id == updated.id {
            liveProgramme = GuideSelectedProgramme(event: updated, serverID: selection.serverID, channelName: selection.channelName)
        }
        if sameServer { await model.refreshRecordingIndex(api: api) }
        return updated
    }

    @State private var choosingDate = false

    private var dateControls: some View {
        WorkspaceHeaderRow(spacing: 6, tight: iconFilters) {
            Button { changeDay(by: -1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(L10n.text("guidePreviousDay"))
            ViewThatFits(in: .horizontal) {
                dayStrip.fixedSize(horizontal: true, vertical: false)
                WorkspaceMenu(title: dayLabel(day), symbol: "calendar") {
                    ForEach(0..<7, id: \.self) { offset in
                        let date = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())) ?? day
                        Button { navigate(to: date) } label: {
                            if Calendar.current.isDate(day, inSameDayAs: date) { Label(dayLabel(date), systemImage: "checkmark") }
                            else { Text(dayLabel(date)) }
                        }
                    }
                }.accessibilityLabel(L10n.text("guideDay")).accessibilityValue(dayLabel(day))
            }
            .frame(maxWidth: 572)
            Button { changeDay(by: 1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel(L10n.text("guideNextDay"))
            Button { choosingDate.toggle() } label: { Image(systemName: "calendar") }
                .accessibilityLabel(L10n.text("dateJump"))
                .popover(isPresented: $choosingDate) {
                    DatePicker(L10n.text("guideDay"), selection: Binding(get: { day }, set: { navigate(to: $0); choosingDate = false }), displayedComponents: .date)
                        .datePickerStyle(.graphical).padding(10)
                }
            Divider().frame(height: 23)
            Button { navigate(to: Date()) } label: { Label(L10n.text("jumpNow"), systemImage: "clock") }
                .buttonStyle(WorkspaceButtonStyle(prominent: true, tight: iconFilters))
                .fixedSize()
                .contextMenu { Toggle(L10n.text("guideNow"), isOn: $session.nowOnly) }
            let evening = Calendar.current.date(bySettingHour: 20, minute: 15, second: 0, of: day) ?? day
            Button {
                nowOnly = false
                navigation = GuideNavigation(target: evening, isToday: false)
            } label: {
                let time = L10n.time(evening, seconds: false, format: clockFormat)
                if iconFilters { Text(time) } else { Label(time, systemImage: "clock") }
            }.fixedSize()
            Spacer(minLength: 4)
            Button { compactRows.toggle() } label: {
                Image(systemName: compactRows ? "rectangle.grid.1x2" : "rectangle.grid.1x3")
            }
            .help(L10n.text(compactRows ? "guideStandardRows" : "guideCompactRows"))
            .accessibilityLabel(L10n.text(compactRows ? "guideStandardRows" : "guideCompactRows"))
            .accessibilityIdentifier("guideRowHeight")
            HStack(spacing: 0) {
                zoomButton(direction: -1)
                Divider().frame(height: 19)
                Text(GuideTimelineZoom.normalized(guideZoom).formatted(.percent.precision(.fractionLength(0)).locale(language.language.locale)))
                    .font(.system(size: 13, weight: .medium).monospacedDigit()).frame(width: 59)
                Divider().frame(height: 19)
                zoomButton(direction: 1)
            }.workspaceSegments()
        }
    }

    private func dayLabel(_ date: Date) -> String {
        let label = date.formatted(.dateTime.weekday(.abbreviated).day().locale(language.language.locale))
        return Calendar.current.isDateInToday(date) ? L10n.text("guideToday") + " · " + label : label
    }

    private var dayStrip: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let selected = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: day)).day
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
                WorkspaceTab(title: dayLabel(date), selected: selected == offset, fillsWidth: true) { navigate(to: date) }
                    .overlay(alignment: .leading) {
                        if offset > 0, selected != offset, selected != offset - 1 { WorkspaceSegmentDivider() }
                    }
            }
        }.frame(height: 33).workspaceSegments()
    }

    private func zoomButton(direction: Int) -> some View {
        let next = GuideTimelineZoom.step(guideZoom, by: direction)
        return Button { guideZoom = next } label: {
            Image(systemName: direction < 0 ? "minus" : "plus")
                .frame(width: 34, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(next == GuideTimelineZoom.normalized(guideZoom))
        .accessibilityLabel(L10n.text(direction < 0 ? "guideZoomOut" : "guideZoomIn"))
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
        WorkspaceMenu(title: model.channels.first(where: { $0.uuid == channel })?.name ?? L10n.text("guideAllChannels"),
                      symbol: "tv", iconOnly: iconFilters) {
            Picker(L10n.text("guideChannel"), selection: $session.channel) {
                Text(L10n.text("guideAllChannels")).tag("")
                ForEach(visibleChannels, id: \.uuid) { item in Text(item.name).tag(item.uuid) }
            }.pickerStyle(.inline)
        }.frame(minWidth: iconFilters ? nil : 90, idealWidth: iconFilters ? nil : 170,
                maxWidth: iconFilters ? nil : 200)
    }

    private var groupBinding: Binding<String> {
        Binding(get: { tag }, set: { value in tag = value; GuideGroupPreferences.save(value, serverID: guideServerID) })
    }

    private func refreshGuide() {
        refreshID = UUID()
    }

    private var refreshAndCount: some View {
        HStack(spacing: 8) {
            if model.loading { ProgressView().controlSize(.small) }
            WorkspaceCount(title: L10n.count(model.eventCount(for: query), one: "guideCountOne", many: "guideCount"))
            WorkspaceRefreshButton(action: refreshGuide)
        }
    }
}

/// Keep the programme width independent of whether the vertical scroller is needed.
/// A wider image can increase the document height just as the scroller disappears.
struct ProgrammeDetailScrollView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var scrollerStyle = NSScroller.preferredScrollerStyle

    var body: some View {
        GeometryReader { viewport in
            let available = NSScrollView.contentSize(forFrameSize: viewport.size, horizontalScrollerClass: nil,
                                                    verticalScrollerClass: NSScroller.self, borderType: .noBorder,
                                                    controlSize: .regular, scrollerStyle: scrollerStyle)
            ScrollView {
                content()
                    .frame(width: max(0, floor(available.width)), alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            scrollerStyle = NSScroller.preferredScrollerStyle
        }
    }
}

struct GuideLiveLayout {
    static let aspect: CGFloat = 16 / 9
    static let divider: CGFloat = 11
    static let previewInset: CGFloat = 12
    private let maximumWidth: CGFloat
    let sidebarWidth: CGFloat
    let timelineWidth: CGFloat
    let videoHeight: CGFloat
    let videoInset: CGFloat
    let detailsHeight: CGFloat
    let columnGap: CGFloat
    let rowGap: CGFloat

    init(size: CGSize, preferredWidth: CGFloat, showsVideo: Bool) {
        let width = max(0, size.width), height = max(0, size.height)
        columnGap = min(Self.divider, width)
        rowGap = showsVideo ? min(Self.divider, height) : 0
        let availableWidth = max(0, width - columnGap - min(260, width / 2))
        let previewBudget = max(0, height - rowGap - min(100, height / 2))
        videoInset = showsVideo ? min(Self.previewInset, availableWidth / 2, previewBudget) : 0
        let availableVideoWidth = (previewBudget - videoInset) * Self.aspect
        maximumWidth = showsVideo ? min(availableWidth, availableVideoWidth + 2 * videoInset) : availableWidth
        let minimumWidth = min(220, maximumWidth)
        let preferred = preferredWidth.isFinite ? preferredWidth : 360
        sidebarWidth = min(maximumWidth, max(minimumWidth, preferred))
        timelineWidth = max(0, width - columnGap - sidebarWidth)
        videoHeight = showsVideo ? max(0, sidebarWidth - 2 * videoInset) / Self.aspect : 0
        detailsHeight = max(0, height - rowGap - videoHeight - videoInset)
    }

    func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(maximumWidth, max(min(220, maximumWidth), width))
    }
}

private extension View {
    func guidePanel() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).recordingPanel()
    }
}
