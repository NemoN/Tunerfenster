import SwiftUI

struct LocalRecordingBadge: View {
    @Environment(\.workspaceAccent) private var accent

    var body: some View {
        Text(verbatim: L10n.text("localBadge"))
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color(nsColor: accent.workspace.text))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color(nsColor: accent.workspace.tab), in: RoundedRectangle(cornerRadius: 2))
            .fixedSize()
            .layoutPriority(1)
            .help(L10n.text("offlineAvailable"))
            .accessibilityLabel(L10n.text("offlineAvailable"))
    }
}

struct RecordingsView: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @ObservedObject var library: RecordingLibrary
    @ObservedObject var monitor: Monitor
    @ObservedObject var fleet: ServerFleet
    @Binding var section: RecordingWorkspaceSection
    @Binding var serverFilter: RecordingServerFilter
    @Binding var totalCount: Int
    @Binding var managementRefreshID: UUID
    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @AppStorage(RecordingSort.preferenceKey) private var sort = RecordingSort.dateNewest
    @State private var filters = RecordingFilters()
    @AppStorage(RecordingGrouping.preferenceKey) private var grouping = RecordingGrouping.folders
    @ObservedObject private var offline = OfflineRecordings.shared
    @State private var localDeletionCandidate: OfflineRecording?
    @State private var expandedFolders = RecordingListPreferences().expandedFolders
    @State private var expandedSeries = Set<RecordingSeriesIndex.Key>()

    private var sources: [RecordingServerSource] {
        fleet.recordingSources.filter { !fleet.hasMultipleServers || serverFilter.includes($0.id) }
    }

    var body: some View {
        Group {
            if let management = section.managementSection {
                RecordingManagementView(fleet: fleet, sources: sources, preferredServerID: fleet.activeID,
                                        showServerNames: fleet.hasMultipleServers,
                                        section: management, refreshID: managementRefreshID,
                                        openSection: { section = $0 }, sections: sectionBar)
            } else if fleet.hasMultipleServers && serverFilter == .all {
                FleetRecordingsView(fleet: fleet, library: library, sources: sources,
                                    refreshID: managementRefreshID, totalCount: $totalCount, filters: $filters, sections: sectionBar)
            } else {
                recordingsContent
            }
        }
        .onChange(of: library.restoredSelectionID, initial: true) { _, id in
            if id != nil && filters.active { filters = RecordingFilters() }
        }
        .onChange(of: section) { _, section in
            if section != .recordings {
                if library.opening { library.stopPlayback() }
                else if library.playback.isPlaying && !library.playback.isPaused { library.togglePause() }
            }
        }
        .onAppear {
            offline.refreshAvailability()
            syncLocalRecordings()
            if case .server = serverFilter { serverFilter = .server(fleet.activeID) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            offline.refreshAvailability()
        }
        .onChange(of: offline.items) { _, _ in syncLocalRecordings() }
        .onChange(of: offline.availableIDs) { _, _ in syncLocalRecordings() }
        .onChange(of: monitor.connection) { _, _ in syncLocalRecordings() }
        .onChange(of: fleet.activeID) { _, id in
            if case .server = serverFilter { serverFilter = .server(id) }
            syncLocalRecordings()
        }
        .onChange(of: fleet.nodes.map(\.id)) { _, ids in
            if case .server(let id) = serverFilter, !ids.contains(id) { serverFilter = .all }
            syncLocalRecordings()
        }
        .onChange(of: serverFilter) { _, _ in syncLocalRecordings() }
    }

    @State private var compactSections = true

    private var sectionBar: some View {
        WorkspaceHeaderRow {
            WorkspaceSegmentedPicker(title: L10n.text("recordingsMode"), values: RecordingWorkspaceSection.allCases,
                                     selection: $section, count: { $0 == .recordings ? String(totalCount) : nil }) {
                $0.title
            }.frame(minWidth: 440, idealWidth: 506, maxWidth: 540)
            Spacer(minLength: 0)
            ManualRecordingButton(monitor: monitor, iconOnly: compactSections || fleet.hasMultipleServers) {
                managementRefreshID = UUID()
                section = .planned
            }.fixedSize()
            if fleet.hasMultipleServers {
                let serverName = switch serverFilter {
                case .all: L10n.text("allServers")
                case .server(let id): fleet.nodes.first { $0.id == id }?.profile.label ?? L10n.text("allServers")
                }
                WorkspaceMenu(title: serverName, symbol: "server.rack", iconOnly: compactSections) {
                    Picker(L10n.text("serverList"), selection: Binding(get: { serverFilter }, set: { filter in
                        serverFilter = filter
                        if case .server(let id) = filter { fleet.activate(id) }
                    })) {
                        Text(L10n.text("allServers")).tag(RecordingServerFilter.all)
                        ForEach(fleet.nodes) { node in
                            Text(node.profile.label).tag(RecordingServerFilter.server(node.id))
                                .disabled(node.monitor.connection.address != node.profile.address || node.monitor.connection.username != node.profile.username)
                        }
                    }.pickerStyle(.inline)
                }
                .frame(minWidth: compactSections ? nil : 110, idealWidth: compactSections ? nil : 160, maxWidth: compactSections ? nil : 180)
                .accessibilityLabel(L10n.text("serverList"))
                .accessibilityValue(serverName)
                .help(L10n.text("selectServerHelp"))
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { compactSections = $0 }
    }

    @ViewBuilder private var recordingsContent: some View {
        let snapshot = library.listSnapshot(sort: sort, search: filters.search)
        let filtered = filters.results(in: snapshot, local: library.hasLocalFile, progress: library.progress(for:))
        let series = grouping == .series ? snapshot.catalogue.series.visibleGroups(for: filtered) : []
        let visibleCount = grouping == .series ? series.reduce(0) { $0 + $1.episodes.count } : filtered.count
        VStack(spacing: 0) {
            RecordingFilterBar(filters: $filters, sort: $sort, channels: snapshot.channelNames, count: visibleCount) {
                Task { await library.refresh() }
            }
            .onChange(of: snapshot.rows.count, initial: true) { _, count in totalCount = count }
            sectionBar
            recordingSplit(snapshot: snapshot, filtered: filtered, series: series, visibleCount: visibleCount)
                .recordingWorkspaceInsets()
        }
    }

    private func recordingSplit(snapshot: RecordingListSnapshot, filtered: [SavedRecording],
                                series: [RecordingSeriesIndex.Group], visibleCount: Int) -> some View {
        let term = snapshot.term
        let selectedFolders = snapshot.tree.ancestors[library.selected?.id ?? ""] ?? []
        let columns = snapshot.columns
        let localScope = SelectionStore.scope(for: monitor.connection)
        return RecordingSplitView(name: "TunerfensterRecordingWorkspaceList", isVertical: true, minimumFirst: 255, minimumSecond: 330, initialFraction: 0.27, initialLength: 600) {
            VStack(alignment: .leading, spacing: 10) {
                RecordingLibraryHeader(grouping: $grouping, loading: library.loading)
                if offline.downloadingID != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.text("offlineDownloading", offline.downloadingName ?? ""))
                            .font(.caption).lineLimit(1)
                        Spacer()
                        Button(L10n.text("cancel")) { offline.cancel() }
                    }.padding(.horizontal, 12)
                }
                if let error = offline.error {
                    HStack {
                        Text(error.localizedDescription).foregroundStyle(ThemeColors.warning)
                        Spacer()
                        Button { offline.clearError() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(L10n.text("close"))
                    }.font(.caption).padding(.horizontal, 12)
                }
                if let error = library.error {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning)
                            Text(error.localizedDescription).fixedSize(horizontal: false, vertical: true)
                        }.font(.callout)
                        Button(L10n.text("retryRecordings")) { Task { await library.refresh() } }.disabled(library.loading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(nsColor: .systemYellow).opacity(0.14))
                    .padding(.horizontal, 12)
                }
                if let error = library.deletionError {
                    HStack(alignment: .top, spacing: 8) {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(ThemeColors.warning).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button { library.dismissDeletionError() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel(L10n.text("dismissRecordingDeleteError"))
                    }.padding(.horizontal, 12)
                }
                if let error = library.progressError {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(ThemeColors.warning).font(.callout)
                        Button(L10n.text("retryRecordings")) { Task { await library.retryProgressSync() } }
                    }.padding(.horizontal, 12)
                }
                if (!library.configured || library.loading) && library.displayItems.isEmpty {
                    empty("loadingRecordings", symbol: "rectangle.stack")
                } else if visibleCount == 0 {
                    if grouping == .series {
                        empty(filters.active ? "noMatchingRecordingSeries" : "noRecordingSeries", symbol: "rectangle.stack")
                    } else {
                        empty(filters.active ? "noMatchingRecordings" : "noRecordings", symbol: "folder")
                    }
                } else {
                    GeometryReader { geometry in
                        let compactRows = listStyle.compact(width: geometry.size.width, height: geometry.size.height, minimumWidth: 450)
                        let visibility = columns.visibility(inListWidth: geometry.size.width - 2 * RecordingWorkspaceLayout.listInset - (compactRows ? 39 : 78))
                        ScrollViewReader { proxy in
                        List(selection: Binding<String?>(get: { library.selected?.id }, set: { id in
                            guard let item = library.displayItems.first(where: { $0.id == id }) else { return }
                            library.select(item)
                        })) {
                            if grouping == .series {
                                RecordingSeriesRows(index: snapshot.catalogue.series, groups: series, selectedID: library.selected?.id,
                                                    progress: library.progress(for:), expanded: $expandedSeries,
                                                    source: sources.first { $0.id == fleet.activeID }, monitor: monitor,
                                                    play: { item in Task { await library.play(item) } }) { item in
                                    recordingRow(snapshot.rows[item.id]!, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: false, localScope: localScope, inSeries: true)
                                }
                            } else if filters.active {
                                ForEach(filtered) { item in
                                    recordingRow(snapshot.rows[item.id]!, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: false, localScope: localScope)
                                }
                            } else {
                                ForEach(snapshot.rootEntries) { entry in
                                    switch entry {
                                    case .folder(let folder):
                                        RecordingFolderGroup(folder: folder, snapshot: snapshot, expanded: $expandedFolders) { item in
                                            recordingRow(snapshot.rows[item.id]!, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: true, localScope: localScope)
                                        }
                                    case .recording(let item):
                                        recordingRow(snapshot.rows[item.id]!, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: false, localScope: localScope)
                                    }
                                }
                            }
                        }.listStyle(.inset)
                            .padding(.horizontal, RecordingWorkspaceLayout.listInset)
                            .scrollContentBackground(.hidden)
                            .accessibilityLabel(L10n.text(grouping == .series ? "librarySeries" : "libraryFolders"))
                            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                                guard ids.count == 1, let id = ids.first,
                                      let item = library.displayItems.first(where: { $0.id == id }), item.canPlay || library.hasLocalFile(item) else { return }
                                Task { await library.play(item) }
                            }
                            .onDeleteCommand {
                                if let selected = library.selected { requestDeletion(selected) }
                            }
                            .onChange(of: restoredRowID(filtered: filtered, series: series, selectedFolders: selectedFolders), initial: true) { _, id in
                                guard let id else { return }
                                DispatchQueue.main.async {
                                    proxy.scrollTo(id, anchor: .center)
                                    library.didRevealRestoredSelection(id)
                                }
                            }
                        }
                    }
                }
            }
            .frame(minWidth: 255, idealWidth: 350, maxWidth: .infinity)
            .recordingPanel()
        } second: {
            RecordingPlayerView(library: library, playback: library.playback, monitor: monitor)
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selectedFolders, initial: true) { _, ids in expandedFolders.formUnion(ids) }
        .onChange(of: term) { _, value in if value.isEmpty { expandedFolders.formUnion(selectedFolders) } }
        .onChange(of: expandedFolders) { _, folders in RecordingListPreferences().expandedFolders = folders }
        .alert(L10n.text("deleteRecordingTitle"), isPresented: Binding(
            get: { library.deletionCandidate != nil },
            set: { if !$0 { library.cancelDeletion() } }
        ), presenting: library.deletionCandidate) { item in
            Button(L10n.text("deleteRecordingConfirm"), role: .destructive) { library.confirmDeletion() }
                .disabled(!library.canDelete(item))
            Button(L10n.text("cancel"), role: .cancel) { library.cancelDeletion() }
        } message: { item in
            Text(L10n.text("deleteRecordingMessage", item.name))
        }
        .alert(L10n.text("offlineDeleteTitle"), isPresented: Binding(
            get: { localDeletionCandidate != nil }, set: { if !$0 { localDeletionCandidate = nil } }
        ), presenting: localDeletionCandidate) { item in
            Button(L10n.text("deleteRecordingConfirm"), role: .destructive) { deleteLocal(item) }
            Button(L10n.text("cancel"), role: .cancel) { localDeletionCandidate = nil }
        } message: { Text(L10n.text("offlineDeleteMessage", $0.title)) }
    }

    private func syncLocalRecordings() {
        let scope = SelectionStore.scope(for: monitor.connection)
        var records = offline.localRecordings(scope: scope)
        if !fleet.hasMultipleServers || serverFilter == .all {
            records += offline.unmatchedRecordings(knownScopes: Set(sources.compactMap(\.localScope)))
        }
        library.setLocalRecordings(records, scope: scope)
    }
    private func requestDeletion(_ item: SavedRecording) {
        if library.hasServerRecording(item) { library.requestDeletion(item) }
        else { localDeletionCandidate = offline.item(recordingID: item.id, scope: SelectionStore.scope(for: monitor.connection)) }
    }
    private func deleteLocal(_ item: OfflineRecording) {
        if let selected = library.selected, library.isPlayingLocal(selected),
           offline.item(recordingID: selected.id, scope: SelectionStore.scope(for: monitor.connection))?.id == item.id {
            library.stopPlayback()
        }
        do { try offline.remove(item) }
        catch { offline.setError(.context("offlineDeleteFailed", .wrapping(error))) }
        localDeletionCandidate = nil
    }

    private func recordingRow(_ row: RecordingListRow, columns: RecordingMetadataColumns, visibility: RecordingMetadataColumns.Visibility, compactRows: Bool, inFolder: Bool, localScope: String?, inSeries: Bool = false) -> some View {
        let item = row.item
        let duration = row.duration
        let progress = library.progress(for: item)
        let progressUnknown = !library.hasServerRecording(item) && item.playcount == nil && item.watched == nil &&
            item.playposition == nil && !progress.seen && progress.position == 0
        let progressLabel = progressUnknown ? L10n.text("recordingProgressUnknown") : progress.label
        let local = offline.isAvailable(recordingID: item.id, scope: localScope)
        let localDescription = local ? " · " + L10n.text("offlineAvailable") : ""
        return HStack(spacing: 6) {
            RecordingRowPicture(monitor: monitor, item: item, compact: compactRows)
            Image(systemName: progressUnknown ? "questionmark.circle" : progress.symbol).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                .frame(width: 14).help(progressLabel).accessibilityLabel(progressLabel)
            HStack(spacing: 5) {
                RecordingRowTitle(title: inSeries ? row.episodeTitle : inFolder ? row.folderTitle : row.fullName, item: item, date: row.date,
                                  selected: library.selected?.id == item.id, progress: progress)
                if local { LocalRecordingBadge() }
                if item.isRunning {
                    Image(systemName: "circle.fill").font(.system(size: 8))
                        .foregroundStyle(ThemeColors.recording).layoutPriority(1)
                        .help(row.statusLabel).accessibilityHidden(true)
                }
                if item.hasError || !item.canPlay {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning)
                        .layoutPriority(1).help(row.statusLabel).accessibilityHidden(true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if visibility == .all {
                Text(item.channelname ?? "").foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                    .frame(width: columns.channel, alignment: .center)
                Text(row.date ?? "").foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).monospacedDigit()
                    .frame(width: columns.date, alignment: .leading)
            }
            if visibility != .titleOnly {
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.caption2).frame(width: 12).accessibilityHidden(true)
                    Text(duration ?? "—").monospacedDigit()
                }
                .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                .frame(width: columns.duration, alignment: .trailing)
                .help(L10n.text(duration == nil ? "recordingDurationUnavailable" : "scheduledRecordingDuration"))
            }
            if fleet.hasMultipleServers {
                Text(fleet.activeNode.profile.label).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).lineLimit(1)
                    .frame(maxWidth: 90, alignment: .trailing)
            }
            if library.selected?.id == item.id {
                Menu { recordingActions(item: item, progress: progress, local: local, localScope: localScope) } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).frame(width: 18, height: 22)
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(L10n.text("moreActions"))
            } else {
                Color.clear.frame(width: 18, height: 22).accessibilityHidden(true)
            }
        }
        .font(.caption).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(row.description + " · " + progressLabel + localDescription)
        .frame(minHeight: library.selected?.id == item.id ? 44 : 30)
        .recordingSelection(library.selected?.id == item.id)
        .tag(item.id)
        .id(item.id)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.description + " · " + progressLabel + localDescription)
        .accessibilityAction(named: Text(row.playLabel)) { Task { await library.play(item) } }
        .accessibilityAction(named: Text(L10n.text("deleteRecording"))) { requestDeletion(item) }
        .contextMenu { recordingActions(item: item, progress: progress, local: local, localScope: localScope) }
    }

    @ViewBuilder private func recordingActions(item: SavedRecording, progress: RecordingProgress, local: Bool, localScope: String?) -> some View {
        if let localItem = offline.item(recordingID: item.id, scope: localScope) {
            Button { Task { await library.play(item, local: true) } } label: {
                Label(L10n.text("offlinePlay"), systemImage: "play.circle")
            }.disabled(!local)
            Button {
                if let url = offline.fileURL(for: localItem) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } label: { Label(L10n.text("offlineShowInFinder"), systemImage: "folder") }.disabled(!local)
            Button(role: .destructive) { localDeletionCandidate = localItem } label: {
                Label(L10n.text("offlineDelete"), systemImage: "trash")
            }
            Divider()
        }
        Button { if let api = monitor.programmeAPI { offline.start(item, api: api) } } label: {
            Label(L10n.text("offlineDownload"), systemImage: "arrow.down.circle")
        }.disabled(monitor.programmeAPI.map { !offline.canDownload(item, api: $0) } ?? true)
        Divider()
        Button { library.markSeen(true, for: item) } label: {
            Label(L10n.text("recordingMarkSeen"), systemImage: "eye.fill")
        }.disabled(progress.seen || !library.canMarkSeen(item))
        Button { library.markSeen(false, for: item) } label: {
            Label(L10n.text("recordingMarkUnseen"), systemImage: "circle")
        }.disabled(!progress.seen && progress.position == 0 || !library.canMarkSeen(item))
        Divider()
        Button { Task { await library.play(item) } } label: {
            Label(L10n.text("recordingStartPlayback"), systemImage: "play.fill")
        }.disabled(!item.canPlay)
        Button { Task { await library.play(item, fromBeginning: true) } } label: {
            Label(L10n.text("recordingPlayFromBeginning"), systemImage: "backward.end.fill")
        }.disabled(!item.canPlay)
        Button(role: .destructive) { library.requestDeletion(item) } label: {
            Label(L10n.text("deleteRecording"), systemImage: "trash")
        }.disabled(!library.canDelete(item))
    }

    private func restoredRowID(filtered: [SavedRecording], series: [RecordingSeriesIndex.Group], selectedFolders: [String]) -> String? {
        guard let id = library.restoredSelectionID else { return nil }
        if grouping == .series {
            return series.contains { expandedSeries.contains($0.id) && $0.episodes.contains { $0.id == id } } ? id : nil
        }
        guard filters.active || selectedFolders.allSatisfy(expandedFolders.contains) else { return nil }
        return filtered.contains { $0.id == id } ? id : nil
    }

    private func empty(_ key: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2)
            Text(L10n.text(key)).multilineTextAlignment(.center).font(.callout)
        }.foregroundStyle(.secondary).multilineTextAlignment(.center)
            .padding(RecordingWorkspaceLayout.panelInset).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RecordingMetadataColumns {
    enum Visibility { case all, durationOnly, titleOnly }
    let channel: CGFloat
    let date: CGFloat
    let duration: CGFloat

    func visibility(inListWidth width: CGFloat, serverColumnWidth: CGFloat = 0) -> Visibility {
        // One decision for the whole list, independent of each row's indentation.
        let listInsets: CGFloat = 32
        let minimumTitleWidth: CGFloat = 220
        let base = listInsets + minimumTitleWidth
        if width >= base + channel + date + duration + serverColumnWidth + 70 { return .all }
        if width >= base + duration + 58 { return .durationOnly }
        return .titleOnly
    }

    init(items: [SavedRecording]) {
        self.init(channels: items.compactMap(\.channelname), dates: items.compactMap(\.compactDateLabel), durations: items.compactMap(\.compactDurationLabel))
    }

    init(rows: [RecordingListRow]) {
        self.init(channels: rows.compactMap { $0.item.channelname }, dates: rows.compactMap(\.date), durations: rows.compactMap(\.duration))
    }

    private init(channels: [String], dates: [String], durations: [String]) {
        let font = NSFont.preferredFont(forTextStyle: .caption1, options: [:])
        let dateFont = NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
        channel = min(100, ceil(channels.map {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0))
        date = min(120, ceil(dates.map {
            ($0 as NSString).size(withAttributes: [.font: dateFont]).width
        }.max() ?? 0))
        duration = min(90, 15 + ceil((durations + ["0:00:00"])
            .map { ($0 as NSString).size(withAttributes: [.font: dateFont]).width }.max() ?? 0))
    }
}

struct RecordingFolderGroup<Row: View>: View {
    let folder: RecordingFolder
    let snapshot: RecordingListSnapshot
    @Binding var expanded: Set<String>
    @ViewBuilder let row: (SavedRecording) -> Row

    var body: some View {
        DisclosureGroup(isExpanded: Binding(
            get: { expanded.contains(folder.id) },
            set: { if $0 { expanded.insert(folder.id) } else { expanded.remove(folder.id) } }
        )) {
            ForEach(snapshot.folderEntries[folder.id] ?? []) { entry in
                switch entry {
                case .folder(let child): RecordingFolderGroup(folder: child, snapshot: snapshot, expanded: $expanded, row: row)
                case .recording(let item): row(item)
                }
            }
        } label: {
            RecordingGroupLabel(title: folder.name, symbol: "folder", count: String(folder.count),
                                countDescription: recordingCountLabel(folder.count))
        }
        .accessibilityIdentifier("recordingFolder/\(folder.id)")
    }
}

struct RecordingPlayerView: View {
    @EnvironmentObject private var playbackWindow: PlaybackWindow
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var library: RecordingLibrary
    @ObservedObject var playback: Playback
    @ObservedObject var monitor: Monitor
    private var needsStart: Bool { !library.playbackRequested }
    private var needsReplay: Bool { playback.ended || playback.failed || library.playbackError != nil }
    private var playerMessage: String {
        if let error = library.playbackError { return error.localizedDescription }
        if library.playbackInterrupted { return L10n.text("recordingPlaybackInterrupted") }
        if playback.ended { return L10n.text("recordingPlaybackEnded") }
        if playback.failed { return L10n.text("recordingPlaybackInterrupted") }
        return playback.status
    }

    var body: some View {
        Group {
            if let item = library.selected {
                GeometryReader { geometry in
                    let expansion = layoutProgress(geometry.size.width, from: 410, to: 540)
                    if item.subtitleText != nil || item.detail != nil || item.isRunning || item.hasError || (monitor.connected && !item.imageReferences.isEmpty) {
                        // Keep room for two rows of controls and the scrollable programme details.
                        let minimumPlayer = max(165, min(250 - 85 * expansion, geometry.size.height - 71))
                        RecordingSplitView(name: "TunerfensterRecordingPlayerWorkspace", isVertical: false,
                                           minimumFirst: minimumPlayer, minimumSecond: 60, initialFraction: 0.78,
                                           initialLength: geometry.size.height, proportionalResize: true) {
                            playbackPanel(item, headerExpansion: expansion, hasDetails: true).frame(maxHeight: .infinity)
                        } second: {
                            programmeDetails(item).frame(maxHeight: .infinity).recordingPanel()
                        }
                    } else {
                        playbackPanel(item, headerExpansion: expansion, hasDetails: false)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "play.rectangle").font(.system(size: 36, weight: .light))
                    Text(L10n.text("selectRecording")).font(.headline)
                    Text(library.playbackError?.localizedDescription ?? L10n.text("selectRecordingHelp"))
                        .font(.callout).multilineTextAlignment(.center)
                }.foregroundStyle(.secondary).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .recordingPanel()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @State private var compactHeader = false

    private func playbackPanel(_ item: SavedRecording, headerExpansion: CGFloat, hasDetails: Bool) -> some View {
        GeometryReader { space in
            let tight = space.size.height < 230
            let compact = hasDetails && (tight || (space.size.height < 300 && (item.isRunning || item.hasError)))
            VStack(alignment: .leading, spacing: tight ? 4 : 8) {
                recordingHeader(item, expansion: headerExpansion, compact: compact)
                player(item)
            }
            .padding(tight ? 6 : RecordingWorkspaceLayout.panelInset)
            .onChange(of: compact, initial: true) { _, value in compactHeader = value }
        }
        .recordingPanel()
    }

    private func recordingHeader(_ item: SavedRecording, expansion headerExpansion: CGFloat, compact: Bool) -> some View {
        let metadata = [item.subtitleText, item.channelname, item.dateLabel].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8 + 4 * headerExpansion) {
                if !compact, let channel = monitor.recordingChannel(for: item), channel.hasLogoReference {
                    WorkspaceChannelLogo(monitor: monitor, channel: channel).frame(width: 40 + 24 * headerExpansion, height: 34)
                    Divider().frame(height: 32)
                }
                VStack(alignment: .leading, spacing: 4) {
                    RecordingHeaderLine {
                        Text(item.programmeTitle).font(.system(size: compact ? 16 : 18, weight: .bold))
                            .lineLimit(2).minimumScaleFactor(0.82).textSelection(.enabled).help(item.programmeTitle)
                    }
                    if !compact {
                        RecordingHeaderLine {
                            Text(metadata).font(.system(size: 13)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                                .lineLimit(2).minimumScaleFactor(0.9).help(metadata)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Button(L10n.text("recordingPlayFromBeginning")) { Task { await library.play(item, fromBeginning: true, preserveSource: true) } }
                        .disabled(!item.canPlay && !library.hasLocalFile(item))
                    Button(L10n.text("fullScreen")) { playbackWindow.toggleFullScreen() }.disabled(needsStart)
                    Button(L10n.text("deleteRecording"), role: .destructive) { library.requestDeletion(item) }.disabled(!library.canDelete(item))
                } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize().accessibilityLabel(L10n.text("moreActions"))
            }
            if !compact { recordingStatus(item) }
        }
    }

    @ViewBuilder private func recordingStatus(_ item: SavedRecording) -> some View {
        if item.hasError {
            Label(item.failureReason, systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(ThemeColors.warning)
        }
        if item.isRunning, monitor.connected, let api = monitor.programmeAPI, !api.connection.isRemote {
            RecordingExtensionControl(api: api, uuid: item.id, stop: item.stop_real) {
                Task { await library.refresh(background: true) }
            }
            .id(item.id).id(ObjectIdentifier(api))
        }
    }

    private func player(_ item: SavedRecording) -> some View {
        return VStack(alignment: .leading, spacing: 4) {
            ZStack {
                Color.black
                if !item.canPlay && !library.hasLocalFile(item) {
                    Text(item.statusLabel).foregroundStyle(.white).padding(20)
                } else if needsStart {
                    Button { Task { await library.play(item) } } label: {
                        Label(library.progress(for: item).playLabel, systemImage: "play.fill")
                    }.controlSize(.large).accessibilityIdentifier("startSelectedRecording")
                } else {
                    VideoSurface(playback: playback, cornerRadius: 8, onDoubleClick: playbackWindow.toggleFullScreen)
                        .opacity(playback.hasVideo ? 1 : 0)
                    if library.opening || !playback.hasVideo || needsReplay {
                        VStack(spacing: 8) {
                            if library.opening { ProgressView().controlSize(.small) }
                            Text(playerMessage).font(.callout).multilineTextAlignment(.center)
                            RecordingEpisodeEndView(library: library, playback: playback)
                        }.padding(20).foregroundStyle(.white)
                            .background { VideoBackdrop().clipShape(RoundedRectangle(cornerRadius: 6)) }
                    }
                }
            }
            .environment(\.colorScheme, .dark)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            RecordingTransportView(library: library, playback: playback, item: item)
            if !needsStart && playback.resumeFailed {
                Label(L10n.text("recordingResumeFailed"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(ThemeColors.warning)
            }
        }
    }

    @AppStorage(TitlePictureStyle.key) private var pictureStyle = TitlePictureStyle.card
    private func programmeDetails(_ item: SavedRecording) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                // Keep the entire header reachable when the upper pane is too short
                // for both the metadata and the playback controls.
                if compactHeader {
                    recordingStatus(item)
                    Text([item.channelname, item.dateLabel].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                }
                ProgrammeHeading(api: monitor.connected ? monitor.programmeAPI : nil, references: item.imageReferences) {
                    Text(compactHeader || pictureStyle == .wide ? item.programmeTitle : L10n.text("recordingProgrammeDetails"))
                        .font(pictureStyle == .wide ? .title2.bold() : .subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle = item.subtitleText {
                    Text(subtitle).font(.system(size: 15, weight: .bold)).textSelection(.enabled)
                }
                ProgrammeArtwork(api: monitor.connected ? monitor.programmeAPI : nil,
                                 references: item.imageReferences, detail: item.detail, hasHeading: true)
            }
                .frame(maxWidth: pictureStyle == .wide ? .infinity : 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(RecordingWorkspaceLayout.panelInset)
                .background(AutomaticScrollIndicators())
        }
        .accessibilityLabel(L10n.text("recordingProgrammeDetails"))

    }
}

extension View {
    func recordingPanel(fill: some ShapeStyle = Color(nsColor: WorkspacePalette.panel)) -> some View {
        background(fill, ignoresSafeAreaEdges: [])
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: WorkspacePalette.panelBorder), lineWidth: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// Reclaims the second line gradually after the full text fits on one line.
private struct RecordingHeaderLine: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let text = subviews[0]
        let ideal = text.sizeThatFits(.unspecified)
        guard let width = proposal.width, width.isFinite else { return ideal }
        let measured = text.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let expansion = layoutProgress(width, from: ideal.width, to: ideal.width + 64)
        guard expansion < 1 else { return CGSize(width: width, height: measured.height) }
        let wrapped = text.sizeThatFits(ProposedViewSize(width: max(1, ideal.width / 2), height: nil))
        let reserve = wrapped.height + (ideal.height - wrapped.height) * expansion
        return CGSize(width: width, height: max(measured.height, reserve))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
