import SwiftUI

struct RecordingServerSource: Sendable {
    let id: String
    let name: String
    let api: API?
    var localScope: String? = nil
    var timeZone: TimeZone = .autoupdatingCurrent
    var reception = PlanReception()
}

@MainActor
final class FleetRecordingCatalogue: ObservableObject {
    static let localGroupID = "__local_recordings__"
    final class Group: Identifiable, Equatable {
        let id: String
        let name: String
        let items: [SavedRecording]
        let roots: [RecordingStorage]
        let remoteIDs: Set<String>
        let error: AppError?
        private let cache = RecordingListCache()

        init(id: String, name: String, remote: [SavedRecording], local: [SavedRecording] = [], roots: [RecordingStorage], error: AppError?) {
            self.id = id; self.name = name; self.roots = roots; self.error = error
            let ids = Set(remote.map(\.id))
            self.remoteIDs = ids
            self.items = remote + local.filter { !ids.contains($0.id) }
        }

        @MainActor convenience init(source: RecordingServerSource, library: RecordingLibrary, local: [SavedRecording]) {
            let online = source.api != nil && library.configured
            self.init(id: source.id, name: source.name, remote: online ? library.items : [], local: local,
                      roots: online ? library.storageRoots : [],
                      error: online ? library.error : .message("managementDisconnected"))
        }

        static func == (lhs: Group, rhs: Group) -> Bool {
            lhs === rhs || (lhs.id == rhs.id && lhs.name == rhs.name && lhs.items == rhs.items &&
                lhs.roots == rhs.roots && lhs.remoteIDs == rhs.remoteIDs && lhs.error == rhs.error)
        }

        func snapshot(sort: RecordingSort, search: String) -> RecordingListSnapshot {
            cache.snapshot(items: items, storageRoots: roots, sort: sort, search: search)
        }
    }
    private struct Result: Sendable {
        let id: String, name: String
        let items: [SavedRecording]
        let roots: [RecordingStorage]
        let error: AppError?
    }
    @Published private(set) var groups = [Group]()
    @Published private(set) var loading = false
    private var generation = UUID()
    private var localRevisions = [String: Int]()
    private var cachedColumns: (language: AppLanguage, format: ClockFormat, timeZone: String, value: RecordingMetadataColumns)?

    func refresh(_ sources: [RecordingServerSource], active: (id: String, library: RecordingLibrary)? = nil, background: Bool = false,
                 localRecordings: [String: [SavedRecording]] = [:], unmatched: [SavedRecording] = []) async {
        let token = UUID(); generation = token
        let revisions = localRevisions
        if !background || groups.isEmpty { loading = true }
        let offline = AppError.message("managementDisconnected")
        let results = await withTaskGroup(of: Result.self, returning: [Result].self) { group in
            for source in sources where source.id != active?.id {
                group.addTask {
                    guard let api = source.api else { return Result(id: source.id, name: source.name, items: [], roots: [], error: offline) }
                    do {
                        async let roots = try? api.recordingStorageRoots()
                        let records = try await api.savedRecordings().filter(\.isExisting)
                        var unique = [String: SavedRecording]()
                        for item in records where unique[item.id] == nil { unique[item.id] = item }
                        let sorted = unique.values.sorted {
                            ($0.start ?? 0) == ($1.start ?? 0) ? $0.id < $1.id : ($0.start ?? 0) > ($1.start ?? 0)
                        }
                        return Result(id: source.id, name: source.name, items: sorted, roots: await roots ?? [], error: nil)
                    } catch {
                        return Result(id: source.id, name: source.name, items: [], roots: [], error: AppError.wrapping(error))
                    }
                }
            }
            var results = [Result]()
            for await result in group { results.append(result) }
            return results
        }
        guard generation == token, !Task.isCancelled else { return }
        let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        var next = sources.compactMap { source -> Group? in
            if let active, active.id == source.id {
                return Group(source: source, library: active.library, local: localRecordings[source.id] ?? [])
            }
            if localRevisions[source.id] != revisions[source.id], let existing = groups.first(where: { $0.id == source.id }) {
                return existing
            }
            guard let result = byID[source.id] else { return nil }
            let previous = Dictionary(uniqueKeysWithValues: (groups.first { $0.id == source.id }?.items ?? []).map { ($0.id, $0) })
            let items = result.items.map { value in
                var item = value
                if item.fileDuration == nil { item.fileDuration = previous[item.id]?.fileDuration }
                return item
            }
            return Group(id: result.id, name: result.name, remote: items, local: localRecordings[result.id] ?? [],
                         roots: result.roots, error: result.error)
        }
        if !unmatched.isEmpty {
            next.append(Group(id: Self.localGroupID, name: L10n.text("offlineTitle"), remote: [], local: unmatched, roots: [], error: nil))
        }
        if groups != next {
            // Keep the prepared search data for servers whose catalogue did not change.
            let previous = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
            cachedColumns = nil
            groups = next.map { group in
                if let old = previous[group.id], old == group { return old }
                return group
            }
        }
        if loading { loading = false }
    }

    func replaceActive(_ group: Group) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }), groups[index] != group else { return }
        localRevisions[group.id, default: 0] += 1
        cachedColumns = nil
        groups[index] = group
    }

    func columns(sort: RecordingSort, search: String) -> RecordingMetadataColumns {
        let language = L10n.language, format = ClockFormat.current, timeZone = TimeZone.current.identifier
        if let cachedColumns, cachedColumns.language == language, cachedColumns.format == format, cachedColumns.timeZone == timeZone {
            return cachedColumns.value
        }
        let rows = groups.flatMap { Array($0.snapshot(sort: sort, search: search).rows.values) }
        let value = RecordingMetadataColumns(rows: rows)
        cachedColumns = (language, format, timeZone, value)
        return value
    }
}

struct FleetRecordingsView<Sections: View>: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var library: RecordingLibrary
    let sources: [RecordingServerSource]
    let refreshID: UUID
    @Binding var totalCount: Int
    @Binding var filters: RecordingFilters
    let sections: Sections
    @StateObject private var catalogue = FleetRecordingCatalogue()
    @ObservedObject private var offline = OfflineRecordings.shared
    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @AppStorage(RecordingSort.preferenceKey) private var sort = RecordingSort.dateNewest
    @AppStorage(RecordingGrouping.preferenceKey) private var grouping = RecordingGrouping.folders
    @State private var reload = UUID()
    @State private var selection: RecordingServerItemID?
    @State private var revealID: RecordingServerItemID?
    @State private var pending: Pending?
    @State private var actionError: AppError?
    @State private var localDeletionCandidate: OfflineRecording?
    @State private var expanded = RecordingListPreferences().expandedFolders
    @State private var expandedSeries: [String: Set<RecordingSeriesIndex.Key>] = [:]

    private enum Action {
        case select, play, playLocal, playFromBeginning, seen(Bool), delete, download
        var isLocalAction: Bool { if case .playLocal = self { return true }; return false }
        var isPlaybackOrSelection: Bool {
            switch self { case .select, .play, .playFromBeginning: return true; default: return false }
        }
    }
    private struct Pending { let id: RecordingServerItemID; let action: Action; let token = UUID() }
    private var sourceIdentity: String {
        sources.map { "\($0.id)|\($0.name)|\($0.localScope ?? "")|\($0.api?.connection.address ?? "")|\($0.api?.connection.username ?? "")|\($0.api?.connection.auth ?? "")" }.joined(separator: ";")
            + "|" + offline.items.map(\.id).sorted().joined(separator: "|") + "|" + offline.availableIDs.sorted().joined(separator: "|")
    }
    private var localRecords: [String: [SavedRecording]] {
        Dictionary(uniqueKeysWithValues: sources.map { source in
            (source.id, offline.localRecordings(scope: source.localScope).map(\.0))
        })
    }
    private var unmatchedRecords: [(SavedRecording, URL?)] {
        offline.unmatchedRecordings(knownScopes: Set(sources.compactMap(\.localScope)))
    }

    var body: some View {
        let snapshots = catalogue.groups.map { $0.snapshot(sort: sort, search: filters.search) }
        let results = Dictionary(uniqueKeysWithValues: zip(catalogue.groups, snapshots).map { group, snapshot in
            let scope = sources.first { $0.id == group.id }?.localScope
            return (group.id, filters.results(in: snapshot, local: { offline.isAvailable(recordingID: $0.id, scope: scope) },
                                              progress: { progress(for: $0, in: group) }))
        })
        let series = grouping == .series ? Dictionary(uniqueKeysWithValues: zip(catalogue.groups, snapshots).map { group, snapshot in
            (group.id, snapshot.catalogue.series.visibleGroups(for: results[group.id, default: []]))
        }) : [:]
        let visibleCount = grouping == .series
            ? series.values.joined().reduce(0) { $0 + $1.episodes.count }
            : results.values.reduce(0) { $0 + $1.count }
        VStack(spacing: 0) {
            RecordingFilterBar(filters: $filters, sort: $sort,
                               channels: Set(snapshots.flatMap(\.channelNames)).sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                               count: visibleCount) {
                reload = UUID()
                Task { await library.refresh() }
            }
            sections
            librarySplit(results: results, series: series, visibleCount: visibleCount)
                .recordingWorkspaceInsets()
        }
        .onChange(of: snapshots.reduce(0) { $0 + $1.rows.count }, initial: true) { _, count in totalCount = count }
    }

    private func librarySplit(results: [String: [SavedRecording]], series: [String: [RecordingSeriesIndex.Group]],
                              visibleCount: Int) -> some View {
        RecordingSplitView(name: "TunerfensterRecordingWorkspaceList", isVertical: true, minimumFirst: 255, minimumSecond: 330, initialFraction: 0.27, initialLength: 600) {
            VStack(alignment: .leading, spacing: 10) {
                RecordingLibraryHeader(grouping: $grouping, loading: catalogue.loading || library.loading)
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
                if let error = library.deletionError {
                    HStack {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning)
                        Spacer()
                        Button { library.dismissDeletionError() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel(L10n.text("dismissRecordingDeleteError"))
                    }.font(.caption).padding(.horizontal, 12)
                }
                if let error = library.progressError {
                    HStack {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning)
                        Spacer()
                        Button(L10n.text("retryRecordings")) { Task { await library.retryProgressSync() } }
                    }.font(.caption).padding(.horizontal, 12)
                }
                if let error = actionError {
                    HStack {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning)
                        Spacer()
                        Button { actionError = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel(L10n.text("close"))
                    }.font(.caption).padding(.horizontal, 12)
                }
                ForEach(catalogue.groups.filter { $0.error != nil }) { group in
                    Label("\(group.name): \(group.error?.localizedDescription ?? "")", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(ThemeColors.warning).padding(.horizontal, 12)
                }
                if (catalogue.loading && catalogue.groups.isEmpty) ||
                    (library.loading && catalogue.groups.allSatisfy({ $0.items.isEmpty })) {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !catalogue.groups.isEmpty && catalogue.groups.allSatisfy({ $0.error != nil && $0.items.isEmpty }) {
                    Text(L10n.text("managementAllUnavailable"))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleCount == 0 {
                    let message = grouping == .series
                        ? (filters.active ? "noMatchingRecordingSeries" : "noRecordingSeries")
                        : (filters.active ? "noMatchingRecordings" : "noRecordings")
                    VStack(spacing: 10) {
                        Image(systemName: grouping == .series ? "rectangle.stack" : "folder").font(.title2)
                        Text(L10n.text(message)).font(.callout)
                    }.foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(RecordingWorkspaceLayout.panelInset).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { geometry in
                    let columns = catalogue.columns(sort: sort, search: filters.search)
                    let compactRows = listStyle.compact(width: geometry.size.width, height: geometry.size.height, minimumWidth: 450)
                        let visibility = columns.visibility(inListWidth: geometry.size.width - 2 * RecordingWorkspaceLayout.listInset - (compactRows ? 39 : 78), serverColumnWidth: 96)
                    ScrollViewReader { proxy in
                    List(selection: Binding(get: { selection }, set: { id in
                        guard let id, let item = find(id) else { return }
                        request(id, item: item, action: .select)
                    })) {
                        ForEach(catalogue.groups) { group in
                            let snapshot = group.snapshot(sort: sort, search: filters.search)
                            let localScope = sources.first { $0.id == group.id }?.localScope
                            let matches = results[group.id, default: []]
                            let groups = series[group.id, default: []]
                            if grouping == .series ? !groups.isEmpty : !matches.isEmpty {
                                Section(group.name) {
                                    if grouping == .series {
                                        RecordingSeriesRows(index: snapshot.catalogue.series, groups: groups,
                                                            selectedID: selection?.serverID == group.id ? selection?.itemID : nil,
                                                            progress: { progress(for: $0, in: group) },
                                                            expanded: Binding(get: { expandedSeries[group.id, default: []] },
                                                                              set: { expandedSeries[group.id] = $0 }),
                                                            source: sources.first { $0.id == group.id },
                                                            monitor: fleet.nodes.first { $0.id == group.id }?.monitor,
                                                            play: { item in
                                                                request(.init(serverID: group.id, itemID: item.id), item: item,
                                                                        action: group.remoteIDs.contains(item.id) ? .play : .playLocal)
                                                            }) { item in
                                            row(item, group: group, snapshot: snapshot, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: false, localScope: localScope, inSeries: true)
                                        }
                                    } else if filters.active {
                                        ForEach(matches) { item in row(item, group: group, snapshot: snapshot, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: false, localScope: localScope) }
                                    } else {
                                        ForEach(snapshot.rootEntries) { entry in
                                            switch entry {
                                            case .folder(let folder):
                                                RecordingFolderGroup(folder: folder, snapshot: snapshot, expanded: folders(for: group.id)) { item in
                                                    row(item, group: group, snapshot: snapshot, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: true, localScope: localScope)
                                                }
                                            case .recording(let item): row(item, group: group, snapshot: snapshot, columns: columns, visibility: visibility, compactRows: compactRows, inFolder: false, localScope: localScope)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .padding(.horizontal, RecordingWorkspaceLayout.listInset)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel(L10n.text(grouping == .series ? "librarySeries" : "libraryFolders"))
                    .contextMenu(forSelectionType: RecordingServerItemID.self) { _ in } primaryAction: { ids in
                        guard ids.count == 1, let id = ids.first, let item = find(id),
                              item.canPlay || offline.isAvailable(recordingID: item.id, scope: sources.first { $0.id == id.serverID }?.localScope) else { return }
                        request(id, item: item, action: .play)
                    }
                    .onDeleteCommand {
                        if let id = selection, let item = find(id) {
                            if let group = catalogue.groups.first(where: { $0.id == id.serverID }), !group.remoteIDs.contains(item.id) {
                                localDeletionCandidate = offline.item(recordingID: item.id, scope: sources.first { $0.id == id.serverID }?.localScope)
                            } else if item.canDelete { request(id, item: item, action: .delete) }
                        }
                    }
                    .onChange(of: revealID, initial: true) { _, id in
                        guard let id else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo(id, anchor: .center)
                            if id.serverID == fleet.activeID { library.didRevealRestoredSelection(id.itemID) }
                            revealID = nil
                        }
                    }
                    }
                    }
                }
            }.frame(minWidth: 255, idealWidth: 350, maxWidth: .infinity, maxHeight: .infinity).recordingPanel()
        } second: {
            RecordingPlayerView(library: library, playback: library.playback, monitor: fleet.active)
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: fleet.activeID + "|" + sourceIdentity + "|" + refreshID.uuidString + reload.uuidString + "|" + language.language.rawValue) {
            let active = (id: fleet.activeID, library: library)
            await catalogue.refresh(sources, active: active, localRecordings: localRecords, unmatched: unmatchedRecords.map(\.0))
            guard !Task.isCancelled else { return }
            resolvePending()
            restoreSelection()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await catalogue.refresh(sources, active: active, background: true, localRecordings: localRecords, unmatched: unmatchedRecords.map(\.0))
            }
        }
        .onChange(of: fleet.active.connected) { _, connected in
            if connected && library.error != nil { Task { await library.refresh() } }
        }
        .onChange(of: library.items) { _, _ in syncActive() }
        .onChange(of: library.loading) { _, _ in syncActive() }
        .onChange(of: library.storageRoots) { _, _ in syncActive() }
        .onChange(of: library.error) { _, _ in syncActive() }
        .onChange(of: library.configured) { _, _ in syncActive() }
        .onChange(of: library.selected?.id) { _, id in
            if let id, selection?.itemID != id, pending == nil { selection = nil }
            restoreSelection()
        }
        .onChange(of: fleet.activeID) { _, id in
            if pending?.id.serverID != id { pending = nil; selection = nil }
            resolvePending()
            restoreSelection()
        }
        .onChange(of: expanded) { _, value in RecordingListPreferences().expandedFolders = value }
        .onDisappear { pending = nil }
        .alert(L10n.text("offlineDeleteTitle"), isPresented: Binding(
            get: { localDeletionCandidate != nil }, set: { if !$0 { localDeletionCandidate = nil } }
        ), presenting: localDeletionCandidate) { item in
            Button(L10n.text("deleteRecordingConfirm"), role: .destructive) { deleteLocal(item) }
            Button(L10n.text("cancel"), role: .cancel) { localDeletionCandidate = nil }
        } message: { Text(L10n.text("offlineDeleteMessage", $0.title)) }
        .alert(L10n.text("deleteRecordingTitle"), isPresented: Binding(
            get: { library.deletionCandidate != nil }, set: { if !$0 { library.cancelDeletion() } }
        ), presenting: library.deletionCandidate) { item in
            Button(L10n.text("deleteRecordingConfirm"), role: .destructive) { library.confirmDeletion() }
                .disabled(!library.canDelete(item))
            Button(L10n.text("cancel"), role: .cancel) { library.cancelDeletion() }
        } message: { Text(L10n.text("deleteRecordingMessage", $0.name)) }
    }

    private func folders(for serverID: String) -> Binding<Set<String>> {
        return Binding(get: { FleetRecordingFolderPreferences.folders(for: serverID, in: expanded) }, set: { folders in
            expanded = FleetRecordingFolderPreferences.replacing(folders, for: serverID, in: expanded)
        })
    }
    private func find(_ id: RecordingServerItemID) -> SavedRecording? {
        catalogue.groups.first { $0.id == id.serverID }?.items.first { $0.id == id.itemID }
    }
    private func request(_ id: RecordingServerItemID, item: SavedRecording, action: Action) {
        if id.serverID == FleetRecordingCatalogue.localGroupID {
            selection = id
            let target = fleet.active.recordings
            let scope = sources.first { $0.id == fleet.activeID }?.localScope
            target.setLocalRecordings(offline.localRecordings(scope: scope) + unmatchedRecords, scope: scope)
            switch action {
            case .select: target.select(item)
            case .play, .playLocal: Task { await target.play(item, local: true) }
            case .playFromBeginning: Task { await target.play(item, fromBeginning: true, local: true) }
            case .delete: localDeletionCandidate = offline.item(recordingID: item.id, scope: nil)
            default: break
            }
            return
        }
        switch action {
        case .select, .play, .playLocal, .playFromBeginning: selection = id
        case .seen, .delete, .download:
            if fleet.activeID != id.serverID { selection = nil }
        }
        actionError = nil
        let request = Pending(id: id, action: action)
        pending = request
        fleet.activate(id.serverID)
        guard fleet.activeID == id.serverID else { pending = nil; actionError = .message("managementDisconnected"); return }
        resolvePending()
        if pending?.token == request.token {
            let target = fleet.active.recordings
            Task {
                await target.refresh()
                if pending?.token == request.token { resolvePending(final: !target.loading) }
            }
        }
    }
    private func syncActive() {
        guard library === fleet.active.recordings else { return }
        if !library.loading, let source = sources.first(where: { $0.id == fleet.activeID }) {
            let local = offline.localRecordings(scope: source.localScope).map(\.0)
            catalogue.replaceActive(.init(source: source, library: library, local: local))
        }
        resolvePending(final: !library.loading)
        restoreSelection()
    }
    private func restoreSelection() {
        guard library === fleet.active.recordings, selection == nil, pending == nil,
              let selected = library.selected else { return }
        let id = RecordingServerItemID(serverID: selected.id.hasPrefix("local-only:") ? FleetRecordingCatalogue.localGroupID : fleet.activeID, itemID: selected.id)
        guard find(id) != nil else { return }
        selection = id
        if let group = catalogue.groups.first(where: { $0.id == id.serverID }) {
            let snapshot = group.snapshot(sort: sort, search: filters.search)
            let folders = FleetRecordingFolderPreferences.folders(for: id.serverID, in: expanded)
                .union(snapshot.tree.ancestors[id.itemID] ?? [])
            expanded = FleetRecordingFolderPreferences.replacing(folders, for: id.serverID, in: expanded)
            if snapshot.filtered.contains(where: { $0.id == id.itemID }) { revealID = id }
        }
    }
    private func resolvePending(final: Bool = false) {
        guard let pending, fleet.activeID == pending.id.serverID else { return }
        let target = fleet.active.recordings
        let scope = sources.first { $0.id == pending.id.serverID }?.localScope
        target.setLocalRecordings(offline.localRecordings(scope: scope) + unmatchedRecords, scope: scope)
        if let item = target.displayItems.first(where: { $0.id == pending.id.itemID }),
           (target.hasLocalFile(item) || !item.canPlay),
           pending.action.isLocalAction || (!target.hasServerRecording(item) && pending.action.isPlaybackOrSelection) {
            self.pending = nil
            switch pending.action {
            case .select: target.select(item)
            case .play, .playLocal: Task { await target.play(item, local: true) }
            case .playFromBeginning: Task { await target.play(item, fromBeginning: true, local: true) }
            default: break
            }
            return
        }
        guard target.configured else {
            if final { actionError = .message("managementDisconnected"); self.pending = nil }
            return
        }
        guard !target.loading else { return }
        guard let item = target.items.first(where: { $0.id == pending.id.itemID }) else {
            if final { actionError = target.error ?? .message("recordingFileUnavailable"); self.pending = nil }
            return
        }
        self.pending = nil
        defer { restoreSelection() }
        switch pending.action {
        case .select: target.select(item)
        case .play:
            guard item.canPlay else { actionError = .message("recordingFileUnavailable"); return }
            Task { await target.play(item) }
        case .playLocal:
            guard target.hasLocalFile(item) else { actionError = .message("offlineMissing"); return }
            Task { await target.play(item, local: true) }
        case .playFromBeginning:
            guard item.canPlay else { actionError = .message("recordingFileUnavailable"); return }
            Task { await target.play(item, fromBeginning: true) }
        case .seen(let seen):
            guard target.canMarkSeen(item) else { actionError = .message("recordingProgressUnavailable"); return }
            target.markSeen(seen, for: item)
        case .delete:
            guard target.canDelete(item) else { actionError = .message("recordingDeleteChanged"); return }
            target.requestDeletion(item)
        case .download:
            guard let api = fleet.active.programmeAPI, offline.canDownload(item, api: api) else {
                actionError = .message("offlineDownloadFailed"); return
            }
            offline.start(item, api: api)
        }
    }
    private func deleteLocal(_ item: OfflineRecording) {
        if let selected = library.selected, library.isPlayingLocal(selected),
           offline.item(recordingID: selected.id, scope: sources.first { $0.id == fleet.activeID }?.localScope)?.id == item.id {
            library.stopPlayback()
        }
        do { try offline.remove(item) }
        catch { offline.setError(.context("offlineDeleteFailed", .wrapping(error))) }
        localDeletionCandidate = nil
    }
    private func progress(for item: SavedRecording, in group: FleetRecordingCatalogue.Group) -> RecordingProgress {
        let isActive = group.id == fleet.activeID || group.id == FleetRecordingCatalogue.localGroupID
        return isActive && library === fleet.active.recordings ? library.progress(for: item) : item.progress
    }

    private func row(_ item: SavedRecording, group: FleetRecordingCatalogue.Group, snapshot: RecordingListSnapshot,
                     columns: RecordingMetadataColumns, visibility: RecordingMetadataColumns.Visibility, compactRows: Bool, inFolder: Bool, localScope: String?, inSeries: Bool = false) -> some View {
        let id = RecordingServerItemID(serverID: group.id, itemID: item.id)
        let info = snapshot.rows[item.id]!
        let progress = progress(for: item, in: group)
        let local = offline.isAvailable(recordingID: item.id, scope: localScope)
        let localOnly = !group.remoteIDs.contains(item.id) && offline.item(recordingID: item.id, scope: localScope) != nil
        let progressUnknown = localOnly && item.playcount == nil && item.watched == nil && item.playposition == nil &&
            !progress.seen && progress.position == 0
        let progressLabel = progressUnknown ? L10n.text("recordingProgressUnknown") : progress.label
        return HStack(spacing: 6) {
            RecordingRowPicture(monitor: fleet.nodes.first { $0.id == group.id }?.monitor, item: item, compact: compactRows)
            Image(systemName: progressUnknown ? "questionmark.circle" : progress.symbol).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).frame(width: 14).help(progressLabel)
            HStack(spacing: 5) {
                RecordingRowTitle(title: inSeries ? info.episodeTitle : inFolder ? info.folderTitle : info.fullName, item: item, date: info.date, selected: selection == id, progress: progress)
                if local { LocalRecordingBadge() }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if item.isRunning { Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(ThemeColors.recording) }
            if item.hasError || !item.canPlay { Image(systemName: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning) }
            if visibility == .all {
                Text(item.channelname ?? "").foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).frame(width: columns.channel, alignment: .center)
                Text(info.date ?? "").foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).monospacedDigit().frame(width: columns.date, alignment: .leading)
            }
            if visibility != .titleOnly {
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.caption2).frame(width: 12).accessibilityHidden(true)
                    Text(info.duration ?? "—").monospacedDigit()
                }.foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).frame(width: columns.duration, alignment: .trailing)
                    .help(L10n.text(info.duration == nil ? "recordingDurationUnavailable" : "scheduledRecordingDuration"))
            }
            if visibility == .all { Text(group.name).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).lineLimit(1).frame(width: 90, alignment: .trailing) }
            if selection == id {
                Menu { recordingActions(item: item, progress: progress, local: local, localScope: localScope, id: id, localOnly: localOnly) } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).frame(width: 18, height: 22)
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(L10n.text("moreActions"))
            } else {
                Color.clear.frame(width: 18, height: 22).accessibilityHidden(true)
            }
        }
        .font(.caption).lineLimit(1).frame(minHeight: selection == id ? 44 : 30).recordingSelection(selection == id).tag(id).id(id)
        .help(info.description + " · " + group.name + " · " + progressLabel + (local ? " · " + L10n.text("offlineAvailable") : ""))
        .contextMenu { recordingActions(item: item, progress: progress, local: local, localScope: localScope, id: id, localOnly: localOnly) }
    }

    @ViewBuilder private func recordingActions(item: SavedRecording, progress: RecordingProgress, local: Bool, localScope: String?, id: RecordingServerItemID, localOnly: Bool) -> some View {
        if let localItem = offline.item(recordingID: item.id, scope: localScope) {
            Button { request(id, item: item, action: .playLocal) } label: {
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
        Button { request(id, item: item, action: .download) } label: { Label(L10n.text("offlineDownload"), systemImage: "arrow.down.circle") }
            .disabled(sources.first { $0.id == id.serverID }?.api.map { !offline.canDownload(item, api: $0) } ?? true)
        Divider()
        Button { request(id, item: item, action: .seen(true)) } label: { Label(L10n.text("recordingMarkSeen"), systemImage: "eye.fill") }.disabled(progress.seen || localOnly)
        Button { request(id, item: item, action: .seen(false)) } label: { Label(L10n.text("recordingMarkUnseen"), systemImage: "circle") }.disabled((!progress.seen && progress.position == 0) || localOnly)
        Divider()
        Button { request(id, item: item, action: .play) } label: { Label(L10n.text("recordingStartPlayback"), systemImage: "play.fill") }.disabled(!item.canPlay && !local)
        Button { request(id, item: item, action: .playFromBeginning) } label: { Label(L10n.text("recordingPlayFromBeginning"), systemImage: "backward.end.fill") }.disabled(!item.canPlay && !local)
        Button(role: .destructive) { request(id, item: item, action: .delete) } label: { Label(L10n.text("deleteRecording"), systemImage: "trash") }.disabled(!item.canDelete || localOnly)
    }
}
