import SwiftUI

struct SeriesOverviewView: View {
    let title: String
    let episodes: [SavedRecording]?
    let source: RecordingServerSource?
    let monitor: Monitor?
    let progress: (SavedRecording) -> RecordingProgress
    let play: (SavedRecording) -> Void
    var changed: () -> Void = {}

    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var language = LanguageStore.shared
    @StateObject private var guide = ProgrammeGuideModel()
    @State private var overview: SeriesOverview?
    @State private var season: Int?
    @State private var reload = UUID()
    @State private var loading = true
    @State private var editing: GuideAutoTimerRequest?
    @State private var expanded: String?
    @State private var descriptionExpanded = false
    @State private var listSize = CGSize.zero

    private var compact: Bool { listStyle.compact(width: listSize.width, height: listSize.height, minimumWidth: 570) }
    private var api: API? {
        guard let api = source?.api, !api.connection.isRemote, monitor?.programmeAPI === api else { return nil }
        return api
    }
    private func available(_ item: SavedRecording) -> Bool {
        (api != nil && item.canPlay) || OfflineRecordings.shared.isAvailable(recordingID: item.id, scope: source?.localScope)
    }
    private func start(_ item: SavedRecording) {
        dismiss()
        play(item)
    }

    var body: some View {
        let series = overview ?? SeriesOverview(title: title, episodes: episodes ?? [])
        VStack(spacing: 0) {
            HStack {
                Label(L10n.text("seriesOverview"), systemImage: "rectangle.stack")
                    .font(.headline)
                if let source { Text(source.name).foregroundStyle(.secondary).lineLimit(1).help(source.name) }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                if api != nil {
                    Button { reload = UUID() } label: { Image(systemName: "arrow.clockwise") }
                        .help(L10n.text("retryProgramme")).disabled(loading)
                }
                Button(L10n.text("close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .buttonStyle(WorkspaceButtonStyle(compact: true))
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(WorkspacePalette.chrome)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    heading(series)
                    if series.partial { Text(L10n.text("seriesPartial")).foregroundStyle(.secondary) }
                    if let error = guide.actionError { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
                    seasonPicker(series)
                    if let next = series.next(in: season, seen: { progress($0).seen }, available: available) {
                        Button { start(next) } label: {
                            Label(L10n.text("libraryNextEpisode") + " · " + episodeName(next), systemImage: "play.fill")
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }.buttonStyle(WorkspaceButtonStyle(prominent: true))
                    }
                    episodesList(series)
                    schedule(series)
                    if let source, let api {
                        Divider()
                        ForEach(series.rules) { rule in
                            Button {
                                editing = GuideAutoTimerRequest(serverID: source.id, title: series.title, channel: nil, api: api,
                                    timeZone: source.timeZone, cachedOptions: nil, rule: rule)
                            } label: {
                                Label(L10n.text("guideEditNamedRule", rule.displayTitle), systemImage: "repeat")
                            }
                        }
                        if series.rules.isEmpty && !loading {
                            Button {
                                editing = GuideAutoTimerRequest(serverID: source.id, title: series.title, channel: nil, api: api,
                                    timeZone: source.timeZone, cachedOptions: nil)
                            } label: { Label(L10n.text("guideCreateAutoTimer"), systemImage: "repeat") }
                        }
                    }
                }.padding(18)
            }.onGeometryChange(for: CGSize.self) { $0.size } action: { listSize = $0 }
        }
        .frame(minWidth: 480, idealWidth: 680, maxWidth: 880, minHeight: 370, idealHeight: 610, maxHeight: 820)
        .background(Color(nsColor: WorkspacePalette.canvas))
        .sheet(item: $editing) { request in
            GuideAutoTimerSheet(request: request) {
                editing = nil
                refresh()
            }
        }
        .task(id: reload) {
            loading = true
            guard let source, api != nil else { loading = false; return }
            let value = await SeriesOverview.load(title: title, episodes: episodes, source: source, language: language.language)
            guard !Task.isCancelled else { return }
            if let season, !value.seasons.contains(season) { self.season = nil }
            overview = value
            loading = false
        }
    }

    private func heading(_ series: SeriesOverview) -> some View {
        let items = series.episodes + series.planned
        let image = items.first { !$0.imageReferences.isEmpty }?.imageReferences
            ?? series.airings.first { !$0.imageReferences.isEmpty }?.imageReferences ?? []
        let description = items.first { $0.detail != nil }?.detail ?? series.airings.first?.details
        return VStack(alignment: .leading, spacing: 8) {
            ProgrammeHeading(api: api, references: image) {
                Text(series.title).font(.title.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            }
            ProgrammeArtwork(api: api, references: image, hasHeading: true)
            if let description {
                Text(description).lineLimit(descriptionExpanded ? nil : 3).textSelection(.enabled)
                if description.count > 120 {
                    Button(L10n.text(descriptionExpanded ? "seriesLess" : "seriesMore")) { descriptionExpanded.toggle() }
                        .buttonStyle(.link)
                }
            }
        }
    }

    @ViewBuilder private func seasonPicker(_ series: SeriesOverview) -> some View {
        let seasons = series.seasons
        if !seasons.isEmpty {
            Picker(L10n.text("seriesSeason"), selection: $season) {
                Text(L10n.text("all")).tag(nil as Int?)
                ForEach(seasons, id: \.self) { Text(String($0)).tag(Optional($0)) }
            }.pickerStyle(.menu).fixedSize()
        }
    }

    private func episodeName(_ item: SavedRecording) -> String {
        let title = overview?.title ?? self.title
        let name = RecordingTitle.withoutFolderPrefix(item.name, folders: [title])
        guard let number = RecordingEpisodeNumber(item.episode_disp) else { return name }
        return name == title ? number.label : number.label + " · " + name
    }

    private func includes(_ item: SavedRecording) -> Bool {
        season == nil || RecordingEpisodeNumber(item.episode_disp)?.season == season
    }

    @ViewBuilder private func episodesList(_ series: SeriesOverview) -> some View {
        let items = series.episodes.filter(includes)
        let missing = series.missing(in: season)
        if !items.isEmpty {
            section("recordingsMode", items.count)
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        RecordingRowPicture(monitor: monitor, item: item, compact: compact)
                        Image(systemName: progress(item).symbol).help(progress(item).label)
                        Button { expanded = expanded == item.id ? nil : item.id } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(episodeName(item)).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                                Text([item.channelname, item.dateLabel].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { start(item) } label: { Image(systemName: "play.fill") }
                            .disabled(!available(item)).help(L10n.text("playRecording", item.name))
                    }
                    if expanded == item.id {
                        Text(item.detail ?? item.subtitleText ?? item.name).textSelection(.enabled)
                    }
                }
            }
        }
        if !missing.isEmpty {
            section("seriesGaps", missing.count)
            Text(missing.map(\.label).joined(separator: " · ")).font(.callout).textSelection(.enabled)
        }
    }

    @ViewBuilder private func schedule(_ series: SeriesOverview) -> some View {
        let timers = series.planned.filter(includes)
        let airings = series.airings.filter { season == nil || $0.seasonNumber == season }
        if !timers.isEmpty {
            section("plannedRecordings", timers.count)
            ForEach(timers) { item in
                Label([episodeName(item), item.channelname, item.dateLabel].compactMap { $0 }.joined(separator: " · "),
                      systemImage: "calendar.badge.checkmark")
            }
        }
        if !airings.isEmpty {
            section("seriesAirings", airings.count)
            ForEach(airings) { event in
                HStack {
                    if !compact && !event.imageReferences.isEmpty {
                        ProgrammeThumbnail(api: api, references: event.imageReferences)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        let number = RecordingEpisodeNumber(season: event.seasonNumber, episode: event.episodeNumber)
                        Text([number?.label, event.subtitle ?? event.title].compactMap { $0 }.joined(separator: " · "))
                            .fontWeight(.medium).lineLimit(2)
                        let date = event.startDate.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened)
                            .locale(ClockFormat.current.locale(language.language.locale)))
                        Text([event.channelName, date].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    if event.hasRecording { Text(L10n.text("guideScheduled")).foregroundStyle(.secondary) }
                    else if let api {
                        Button(L10n.text("guideRecord")) {
                            Task {
                                if await guide.schedule(event, api: api, language: language.language, updateLoadedEvents: false) != nil {
                                    refresh()
                                }
                            }
                        }.disabled(loading || !guide.pending.isEmpty || event.stopDate <= Date())
                    }
                }
            }
        }
    }

    private func section(_ key: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 7) {
                Text(L10n.text(key)).font(.headline)
                Text(String(count)).monospacedDigit().foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
    }

    private func refresh() {
        monitor?.guideRefreshID = UUID()
        reload = UUID()
        changed()
    }
}
