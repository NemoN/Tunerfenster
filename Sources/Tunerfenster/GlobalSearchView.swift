import SwiftUI

struct GlobalSearchView: View {
    static let windowID = "globalSearch"

    @ObservedObject var fleet: ServerFleet
    @Binding var kind: GlobalSearchHit.Kind?
    let play: (GlobalSearchHit, Bool) -> Bool
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject private var offline = OfflineRecordings.shared
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var query = ""
    @State private var focusRequest = UUID()
    @State private var selection: GlobalSearchHit.ID?
    @State private var programmes: (request: ProgrammeRequest, batch: GlobalSearch.Batch)?
    @State private var recordings: (request: CatalogueRequest, batch: GlobalSearch.Batch)?
    @State private var scheduled = [GlobalSearchHit.ID: Programme]()
    @State private var scheduling = false
    @State private var actionError: AppError?
    @State private var reload = UUID()

    private struct CatalogueRequest: Hashable {
        let sources: [GlobalSearch.SourceID]
        let reload: UUID
    }

    private struct ProgrammeRequest: Hashable {
        let catalogue: CatalogueRequest
        let term: String
        let language: AppLanguage
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let sources = fleet.recordingSources
        let catalogueRequest = CatalogueRequest(sources: sources.map(GlobalSearch.SourceID.init), reload: reload)
        let programmeRequest = ProgrammeRequest(catalogue: catalogueRequest, term: term, language: language.language)
        let programmeBatch = programmes?.request == programmeRequest ? programmes?.batch : nil
        let recordingBatch = recordings?.request == catalogueRequest ? recordings?.batch : nil
        let connected = sources.contains { $0.api != nil }
        let wantsProgrammes = kind == nil || kind == .programme
        let wantsRecordings = kind == nil || kind == .recording
        let loading = !term.isEmpty && connected && ((wantsProgrammes && programmeBatch == nil) || (wantsRecordings && recordingBatch == nil))
        let failed = (wantsProgrammes && programmeBatch?.failed == true) || (wantsRecordings && recordingBatch?.failed == true)
        let hits = results(sources: sources, programmes: programmeBatch, recordings: recordingBatch)
        let visible = GlobalSearchHit.Kind.allCases.flatMap { kind in hits.lazy.filter { $0.id.kind == kind }.prefix(GlobalSearch.limit) }
        let hasMore = (wantsProgrammes && programmeBatch?.hasMore == true) || hits.count > visible.count
        let selected = visible.first { $0.id == selection }
        let selectedEvent = selected.flatMap(event(for:))

        VStack(spacing: 0) {
            searchField(hits: visible, selected: selected)
            Picker(L10n.text("globalSearchFilter"), selection: $kind) {
                Text(L10n.text("all")).tag(nil as GlobalSearchHit.Kind?)
                ForEach(GlobalSearchHit.Kind.allCases, id: \.self) { item in
                    Text(L10n.text(item.titleKey)).tag(Optional(item))
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 16).padding(.bottom, 10)
            .onChange(of: kind) { _, _ in
                actionError = nil
                focusRequest = UUID()
            }
            Divider()
            resultsView(visible, selected: selected, loading: loading, connected: connected)
            Divider()
            TimelineView(.explicit([Date.distantPast] + (selectedEvent.map { [$0.startDate, $0.stopDate] } ?? []))) { _ in
                footer(selected: selected, loading: loading, failed: failed, hasMore: hasMore)
            }
        }
        .frame(minWidth: 470, idealWidth: 570, minHeight: 310, idealHeight: 440)
        .onAppear {
            kind = nil
            offline.refreshAvailability()
            reload = UUID()
            scheduled = [:]
        }
        .onExitCommand { dismissWindow(id: Self.windowID) }
        .onChange(of: visible.map(\.id), initial: true) { _, ids in
            if selection.map(ids.contains) != true { selection = ids.first }
        }
        .onChange(of: catalogueRequest.sources) { _, _ in scheduled = [:] }
        .task(id: term.isEmpty || !wantsRecordings ? nil : catalogueRequest) {
            guard wantsRecordings, !term.isEmpty, recordings?.request != catalogueRequest else { return }
            let batch = await GlobalSearch.recordings(in: sources)
            if !Task.isCancelled { recordings = (catalogueRequest, batch) }
        }
        .task(id: wantsProgrammes ? programmeRequest : nil) {
            guard wantsProgrammes, !programmeRequest.term.isEmpty, programmes?.request != programmeRequest else { return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            let batch = await GlobalSearch.programmes(in: sources, term: programmeRequest.term,
                                                      language: programmeRequest.language, now: Date())
            if !Task.isCancelled { programmes = (programmeRequest, batch) }
        }
    }

    private func searchField(hits: [GlobalSearchHit], selected: GlobalSearchHit?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            GlobalSearchField(text: $query, placeholder: L10n.text("globalSearchPrompt"), focusRequest: focusRequest,
                              move: { moveSelection(by: $0, in: hits) },
                              submit: { activate(selected, action: $0) },
                              cancel: { dismissWindow(id: Self.windowID) })
                .frame(maxWidth: .infinity)
            if !query.isEmpty {
                Button { query = ""; focusRequest = UUID() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L10n.text("clearSearch"))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    @ViewBuilder private func resultsView(_ hits: [GlobalSearchHit], selected: GlobalSearchHit?, loading: Bool, connected: Bool) -> some View {
        if hits.isEmpty {
            Group {
                if loading { ProgressView(L10n.text("globalSearchLoading")) }
                else {
                    Text(L10n.text(term.isEmpty ? "globalSearchHint" : connected ? "globalSearchNoResults" : kind == .channel || kind == .programme ? "managementDisconnected" : "globalSearchOffline"))
                        .foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding()
        } else {
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(GlobalSearchHit.Kind.allCases, id: \.self) { kind in
                        let section = hits.filter { $0.id.kind == kind }
                        if !section.isEmpty {
                            Section(L10n.text(kind.titleKey)) {
                                ForEach(section) { hit in
                                    row(hit)
                                        .tag(hit.id)
                                        .id(hit.id)
                                        .simultaneousGesture(TapGesture(count: 2).onEnded { startPlayback(hit) })
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .accessibilityIdentifier("globalSearchResults")
                .onKeyPress(.return, phases: .down) { press in
                    let action: GlobalSearch.Action
                    switch press.modifiers {
                    case []: action = .play
                    case .shift: action = .schedule
                    case .option: action = .miniPlayer
                    default: return .ignored
                    }
                    return activate(selected, action: action) ? .handled : .ignored
                }
                .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }
    }

    private func row(_ hit: GlobalSearchHit) -> some View {
        HStack(spacing: 10) {
            Image(systemName: hit.id.kind.symbol).frame(width: 19).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title).fontWeight(.medium).lineLimit(1)
                let detail = detail(for: hit)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 3)
            .accessibilityElement(children: .combine)
    }

    private func footer(selected: GlobalSearchHit?, loading: Bool, failed: Bool, hasMore: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 10) {
                if let actionError {
                    Text(actionError.localizedDescription).foregroundStyle(ThemeColors.warning)
                } else if failed {
                    Text(L10n.text("globalSearchPartial")).foregroundStyle(.secondary)
                    Button(L10n.text("retryRecordings")) { reload = UUID() }.controlSize(.small)
                } else if hasMore {
                    Text(L10n.text("globalSearchMore")).foregroundStyle(.secondary)
                } else if loading {
                    ProgressView().controlSize(.small).accessibilityLabel(L10n.text("globalSearchLoading"))
                }
                Spacer(minLength: 0)
                if scheduling { ProgressView().controlSize(.small).accessibilityLabel(L10n.text("globalSearchSchedule")) }
            }
            if let selected {
                HStack(spacing: 10) {
                    if canSchedule(selected) {
                        RecordingOptionsButton(request: recordingOptions(for: selected)) {
                            Label(L10n.text("recordingOptionsAction"), systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
                        }.help(L10n.text("recordingOptionsAction"))
                        Button(L10n.text("globalSearchSchedule")) { Task { await schedule(selected) } }
                            .help(L10n.text("globalSearchSchedule") + " (⇧↩)")
                            .disabled(scheduling)
                    }
                    if let api = selected.source?.api, !api.connection.isRemote,
                       let target = recordingTarget(for: selected) {
                        RunningRecordingButton(api: api, target: target) { dismissWindow(id: Self.windowID) }
                            .disabled(scheduling)
                    }
                }
                if canPlay(selected) {
                    HStack(spacing: 10) {
                        if selected.id.kind != .recording {
                            Button(L10n.text("watchInMiniPlayer")) { startPlayback(selected, inMiniPlayer: true) }
                                .keyboardShortcut(.return, modifiers: .option)
                                .help(L10n.text("watchInMiniPlayer") + " (⌥↩)")
                                .accessibilityIdentifier("globalSearchMiniPlayer")
                        }
                        let title = L10n.text(selected.id.kind == .recording ? "globalSearchPlay" : "watchLive")
                        Button(title) { startPlayback(selected) }
                            .buttonStyle(.borderedProminent)
                            .help(title + " (↩)")
                    }
                    .disabled(scheduling)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(minHeight: 42)
    }

    private func results(sources: [RecordingServerSource], programmes: GlobalSearch.Batch?, recordings: GlobalSearch.Batch?) -> [GlobalSearchHit] {
        guard !term.isEmpty else { return [] }
        let channelHits = (kind == nil || kind == .channel ? sources : []).filter { $0.api != nil }.flatMap { source in
            let channels = fleet.nodes.first { $0.id == source.id }?.monitor.channels ?? []
            return channels.filter { GlobalSearch.matches($0, term: term, locale: language.language.locale) }
                .map { GlobalSearchHit(source: source, value: .channel($0)) }
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            if order != .orderedSame { return order == .orderedAscending }
            return ($0.source?.id ?? "", $0.id.item) < ($1.source?.id ?? "", $1.id.item)
        }
        let liveHits = GlobalSearch.unique(channelHits + (kind == nil || kind == .programme ? programmes?.hits ?? [] : []))
        guard kind == nil || kind == .recording else { return liveHits }
        let recordingServerIDs = Set(fleet.nodes.filter { $0.monitor.supportedViewingModes.contains(.recordings) }.map(\.id))
        let local = sources.filter { recordingServerIDs.contains($0.id) }.flatMap { source in
            offline.localRecordings(scope: source.localScope).compactMap { item, url in
                url.map { _ in GlobalSearchHit(source: source, value: .recording(item), isOfflineCopy: true) }
            }
        }
        let unmatched = recordingServerIDs.isEmpty ? [] : offline.unmatchedRecordings(knownScopes: Set(sources.compactMap(\.localScope))).compactMap { item, url in
            url.map { _ in GlobalSearchHit(source: nil, value: .recording(item), isOfflineCopy: true) }
        }
        let remoteMatches = (recordings?.hits ?? []).lazy.filter(matchesRecording).prefix(GlobalSearch.limit + 1)
        let recordingHits = GlobalSearch.unique(Array(remoteMatches) + (local + unmatched).filter(matchesRecording))
            .sorted(by: GlobalSearch.newestRecordingFirst)
        return liveHits + recordingHits
    }

    private func matchesRecording(_ hit: GlobalSearchHit) -> Bool {
        guard case .recording(let recording) = hit.value else { return false }
        return recording.matches(term)
    }

    private func event(for hit: GlobalSearchHit) -> Programme? {
        guard case .programme(let event) = hit.value else { return nil }
        return scheduled[hit.id] ?? event
    }

    private func detail(for hit: GlobalSearchHit) -> String {
        let parts: [String?]
        switch hit.value {
        case .channel(let channel):
            parts = [GlobalSearch.channelNumber(channel, locale: language.language.locale)]
        case .programme(let event):
            let current = self.event(for: hit) ?? event
            let status = current.recordingIsRunning ? "recordingInProgress" : "guideScheduled"
            parts = [event.channelName, dateLabel(event.startDate, source: hit.source),
                     current.hasRecording ? L10n.text(status) : nil]
        case .recording(let recording):
            parts = [recording.channelname, recording.start.map { dateLabel(Date(timeIntervalSince1970: $0), source: hit.source) }]
        }
        let server = fleet.hasMultipleServers ? hit.source?.name : nil
        return (parts + [server]).compactMap { $0 }.joined(separator: " · ")
    }

    private func dateLabel(_ date: Date, source: RecordingServerSource?) -> String {
        guard date.timeIntervalSince1970.isFinite else { return "" }
        let locale = ClockFormat.current.locale(language.language.locale)
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                               timeZone: source?.timeZone ?? .autoupdatingCurrent))
    }

    private func recordingTarget(for hit: GlobalSearchHit) -> RunningRecordingTarget? {
        switch hit.value {
        case .channel(let channel): return .channel(channel.uuid)
        case .programme(let event):
            let current = scheduled[hit.id] ?? event
            return current.isCurrent(at: Date()) ? .programme(current) : nil
        case .recording(let recording):
            return recording.isRunning && !hit.isOfflineCopy ? .recording(recording.id) : nil
        }
    }

    private func canPlay(_ hit: GlobalSearchHit) -> Bool {
        hit.id.kind == .recording || hit.liveChannelID(at: Date()) != nil
    }

    private func canSchedule(_ hit: GlobalSearchHit) -> Bool {
        guard let event = event(for: hit), let api = hit.source?.api else { return false }
        return !api.connection.isRemote && event.stopDate > Date() && !event.hasRecording
    }

    private func moveSelection(by offset: Int, in hits: [GlobalSearchHit]) -> Bool {
        guard !hits.isEmpty else { return false }
        let index = hits.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : hits.count)
        selection = hits[min(max(0, index + offset), hits.count - 1)].id
        return true
    }

    private func startPlayback(_ hit: GlobalSearchHit, inMiniPlayer: Bool = false) {
        guard !scheduling, canPlay(hit) else { return }
        actionError = nil
        if play(hit, inMiniPlayer) { dismissWindow(id: Self.windowID) }
        else { actionError = .message("globalSearchPlayUnavailable") }
    }

    private func activate(_ selected: GlobalSearchHit?, action: GlobalSearch.Action) -> Bool {
        guard let selected else { return false }
        switch action {
        case .schedule:
            guard canSchedule(selected) else { return false }
            Task { await schedule(selected) }
        case .miniPlayer:
            guard selected.liveChannelID(at: Date()) != nil else { return false }
            startPlayback(selected, inMiniPlayer: true)
        case .play:
            guard canPlay(selected) else { return false }
            startPlayback(selected)
        }
        return true
    }

    private func recordingOptions(for hit: GlobalSearchHit) -> RecordingOptionsView.Request? {
        guard !scheduling, let api = hit.source?.api, let event = event(for: hit) else { return nil }
        return .init(api: api, target: .programme(title: hit.title, channel: event.channelName,
                                                 startsNow: event.isCurrent(at: Date()))) { options, _ in
            guard await schedule(hit, options: options) else {
                throw actionError ?? AppError.message("recordingProgrammeEnded")
            }
        }
    }

    @discardableResult
    private func schedule(_ hit: GlobalSearchHit, options: RecordingOptions? = nil) async -> Bool {
        guard !scheduling, canSchedule(hit), let event = event(for: hit), let source = hit.source,
              let api = source.api else { return false }
        guard let node = fleet.nodes.first(where: { $0.id == source.id }),
              node.monitor.connected, node.monitor.programmeAPI === api else {
            actionError = .message("managementDisconnected")
            return false
        }
        actionError = nil
        scheduling = true
        defer { scheduling = false }
        let guide = ProgrammeGuideModel()
        if let updated = await guide.schedule(event, api: api, language: language.language, updateLoadedEvents: false, options: options) {
            scheduled[hit.id] = updated
            node.monitor.guideRefreshID = UUID()
            await node.monitor.recordings.refresh(background: true)
            return true
        } else {
            actionError = guide.actionError ?? .message("recordingProgrammeEnded")
            return false
        }
    }
}
