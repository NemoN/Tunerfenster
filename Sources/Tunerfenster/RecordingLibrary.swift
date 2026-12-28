import Foundation
import CoreGraphics
import Combine

struct RecordingText: Decodable, Equatable, Sendable {
    private let values: [String: String]
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let text = try? value.decode(String.self) { values = ["": text] }
        else { values = try value.decode([String: String].self) }
    }
    var localized: String? {
        [values[L10n.language.recordingCode], values[L10n.language.guideCode], values[L10n.language.rawValue], values[""],
         values["eng"], values.keys.sorted().compactMap { values[$0] }.first]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }
}

struct SavedRecording: Decodable, Equatable, Identifiable, Sendable {
    let uuid: String
    var disp_title: String? = nil
    var title: RecordingText? = nil
    var disp_subtitle: String? = nil
    var subtitle: RecordingText? = nil
    var disp_description: String? = nil
    var description: RecordingText? = nil
    var disp_summary: String? = nil
    var summary: RecordingText? = nil
    var image: String? = nil
    var image_still: String? = nil
    var image_backdrop: String? = nil
    var image_poster: String? = nil
    var imageReferences: [String] { ProgrammeImages.references(image_still, image, image_backdrop, image_poster) }
    var channelname: String? = nil
    var channel: String? = nil
    var broadcast: Int? = nil
    var start: Double? = nil
    var stop: Double? = nil
    var start_real: Double? = nil
    var create: Double? = nil

    func liveDelay(position: Double, now: Date) -> Double? {
        let first = files?.compactMap(\.start).filter { $0.isFinite && $0 > 0 }.min()
        let scheduled = start_real.flatMap { $0 > 0 ? $0 : nil } ?? start
        guard let origin = first ?? [scheduled, create].compactMap({ $0 }).filter({ $0.isFinite && $0 > 0 }).max(),
              position.isFinite, position >= 0 else { return nil }
        return max(0, now.timeIntervalSince1970 - origin - position)
    }
    var start_extra: Int? = nil
    var stop_extra: Int? = nil
    var stop_real: Double? = nil
    var duration: Double? = nil
    var fileDuration: Double? = nil
    var filesize: Int64? = nil
    var autorec: String?
    var autorec_caption: String?
    var episode_disp: String?
    // Set on unmatched downloads, which can come from several former servers.
    var offlineRecordingID: String?
    var offlineSeriesScope: String?
    var offlineSeriesTitle: String?
    var seriesTitle: String? { seriesTitle(in: []) }
    func seriesTitle(in folders: [String]) -> String? {
        if let title = offlineSeriesTitle ?? RecordingTitle.explicitSeries(in: detail) { return title }
        guard let baseTitle else { return nil }
        // Older recordings can carry the series as a title prefix in its own folder.
        return folders.last { RecordingTitle.withoutFolderPrefix(baseTitle, folders: [$0]) != baseTitle } ?? baseTitle
    }
    var sched_status: String? = nil
    var status: String? = nil
    var url: String? = nil
    var filename: String? = nil
    var directory: String? = nil
    var config_name: String? = nil
    var files: [RecordingFile]? = nil
    var playposition: Double? = nil
    var playcount: Int? = nil
    var watched: Double? = nil
    var progress: RecordingProgress { .init(playposition: playposition, playcount: playcount, watched: watched) }
    var id: String { uuid }
    private var baseTitle: String? { text(disp_title) ?? title?.localized }
    var programmeTitle: String { baseTitle ?? L10n.text("untitledRecording") }
    var name: String {
        guard let base = baseTitle else { return L10n.text("untitledRecording") }
        return RecordingTitle.display(base, subtitle: subtitleText, detail: detail)
    }
    var detail: String? { text(disp_description) ?? description?.localized ?? text(disp_summary) ?? summary?.localized }
    var subtitleText: String? { text(disp_subtitle) ?? subtitle?.localized }
    func autoTimerID(on serverID: String) -> RecordingServerItemID? {
        guard let autorec, RecordingProgressOutbox.validUUID(autorec) else { return nil }
        return RecordingServerItemID(serverID: serverID, itemID: autorec)
    }
    var isRunning: Bool { ["recording", "recordingError"].contains(sched_status ?? "") }
    var canDelete: Bool {
        uuid.count == 32 && uuid.allSatisfy(\.isHexDigit) && (sched_status ?? "").hasPrefix("completed")
    }
    var isExisting: Bool { !uuid.isEmpty && (isRunning || (sched_status ?? "").hasPrefix("completed") || (filesize ?? 0) > 0) }
    var canPlay: Bool { isExisting && filesize != 0 && (text(url) != nil || (filesize ?? 0) > 0) }
    var hasError: Bool { ["recordingError", "completedError", "completedWarning", "completedRerecord"].contains(sched_status ?? "") }
    var statusLabel: String {
        L10n.text(!canPlay ? "recordingFileUnavailable" : isRunning ? "recordingInProgress" : hasError ? "recordingWithErrors" : "recordingCompleted")
    }
    var dateLabel: String? {
        recordingDate.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(ClockFormat.current.locale(L10n.language.locale))) }
    }
    var compactDateLabel: String? {
        listDateLabel(locale: L10n.language.locale)
    }
    func listDateLabel(locale: Locale, timeZone: TimeZone = .current, format: ClockFormat = .current) -> String? {
        recordingDate.map {
            $0.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: format.locale(locale), timeZone: timeZone)
                .day(.twoDigits).month(.twoDigits)
                .hour(format == .twelveHour ? .defaultDigits(amPM: .abbreviated) : .twoDigits(amPM: .omitted))
                .minute(.twoDigits))
        }
    }
    private var recordingDate: Date? {
        guard let start, start.isFinite else { return nil }
        return Date(timeIntervalSince1970: start)
    }
    var recordedDuration: Double {
        let value: Double
        if let fileDuration, fileDuration.isFinite, fileDuration > 0 { value = fileDuration }
        else if let duration { value = duration }
        else if let start, let stop { value = stop - start }
        else { return 0 }
        return value.isFinite ? max(0, value) : 0
    }
    var compactDurationLabel: String? {
        let value = recordedDuration
        guard value >= 1, value < Double(Int.max) else { return nil }
        let seconds = Int(value)
        return String(seconds / 3600) + String(format: ":%02d:%02d", seconds / 60 % 60, seconds % 60)
    }
    func matches(_ search: String) -> Bool {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [name, channelname, subtitleText, detail].compactMap { $0 }.contains { $0.localizedStandardContains(term) }
    }
    private func text(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? value : nil
    }
}

enum RecordingChannel {
    static func resolve(_ recording: SavedRecording, channels: [Channel]) -> Channel? {
        if let id = recording.channel?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return channels.first { $0.uuid == id }
        }
        guard let name = recording.channelname?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let matches = channels.filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame }
        return matches.count == 1 ? matches[0] : nil
    }
}

protocol RecordingLibraryAPI: Sendable {
    func savedRecordings() async throws -> [SavedRecording]
    func recordingStorageRoots() async throws -> [RecordingStorage]
    func recordingTicketURL(for recording: SavedRecording) async throws -> URL
    func deleteRecording(uuid: String) async throws
    func recordingProgress(uuid: String) async throws -> RecordingProgress
    func saveRecordingProgress(uuid: String, checkpoint: RecordingCheckpoint) async throws -> RecordingProgress
    func commercialData(for recording: SavedRecording, endpoint: CommercialEndpoint) async throws -> RecordingCommercialData
    func recordingFileDurations(for recordings: [SavedRecording], endpoint: CommercialEndpoint) async throws -> [String: Double]
}

extension RecordingLibraryAPI {
    func commercialData(for recording: SavedRecording, endpoint: CommercialEndpoint) async throws -> RecordingCommercialData { .init() }
    func recordingFileDurations(for recordings: [SavedRecording], endpoint: CommercialEndpoint) async throws -> [String: Double] { [:] }
}

private struct RecordingDeletionResponse: Decodable {}

extension API: RecordingLibraryAPI {
    func recordingFileDurations(for recordings: [SavedRecording], endpoint: CommercialEndpoint) async throws -> [String: Double] {
        try await HTSPCommercials.loadFileDurations(recordings: recordings, connection: connection, endpoint: endpoint)
    }

    func commercialData(for recording: SavedRecording, endpoint: CommercialEndpoint) async throws -> RecordingCommercialData {
        guard RecordingProgressOutbox.validUUID(recording.id) else { throw AppError.message("commercialRecordingMissing") }
        return try await HTSPCommercials.load(recording: recording, connection: connection, endpoint: endpoint)
    }

    func savedRecordings() async throws -> [SavedRecording] { try await all("dvr/entry/grid") }
    func recordingStorageRoots() async throws -> [RecordingStorage] { try await all("dvr/config/grid") }

    func recordingProgress(uuid: String) async throws -> RecordingProgress {
        guard RecordingProgressOutbox.validUUID(uuid) else { throw AppError.message("recordingFileUnavailable") }
        let result: GridResponse<SavedRecording> = try await read("idnode/load", query: [
            .init(name: "uuid", value: uuid), .init(name: "grid", value: "1"),
            .init(name: "list", value: "playposition,playcount,watched,sched_status,filesize,url")
        ])
        guard let entry = result.entries.first(where: { $0.id == uuid }), entry.isExisting,
              entry.playposition != nil, entry.playcount != nil else { throw AppError.message("recordingProgressUnavailable") }
        return entry.progress
    }

    func saveRecordingProgress(uuid: String, checkpoint: RecordingCheckpoint) async throws -> RecordingProgress {
        guard RecordingProgressOutbox.validUUID(uuid), (0...Int(UInt32.max)).contains(checkpoint.position) else {
            throw AppError.message("recordingProgressUnavailable")
        }
        let current = try await recordingProgress(uuid: uuid)
        struct Update: Encodable { let uuid: String; let playposition: Int; let playcount: Int? }
        // Position updates preserve watched marks. Only an explicit Unwatched
        // action resets the counter. Retries never increment it again.
        let desiredSeen = checkpoint.seenOverride ?? (checkpoint.seen ? true : nil)
        let count = desiredSeen.map { $0 ? max(1, current.playcount ?? 0) : 0 }
        guard count.map({ (0...Int(UInt32.max)).contains($0) }) ?? true else { throw AppError.message("recordingProgressUnavailable") }
        let data = try JSONEncoder().encode(Update(uuid: uuid, playposition: checkpoint.position, playcount: count))
        let _: RecordingDeletionResponse = try await post("idnode/save", form: [
            .init(name: "node", value: String(decoding: data, as: UTF8.self))
        ])
        let saved = try await recordingProgress(uuid: uuid)
        guard saved.position == checkpoint.position, desiredSeen.map({ saved.seen == $0 }) ?? true else {
            throw AppError.message("recordingProgressUnconfirmed")
        }
        return saved
    }

    func deleteRecording(uuid: String) async throws {
        guard uuid.count == 32, uuid.allSatisfy(\.isHexDigit) else { throw AppError.message("recordingDeleteChanged") }
        // The DVR class's delete action removes both its files and its entry.
        // The library revalidates this single UUID against the DVR grid first.
        let _: RecordingDeletionResponse = try await post("idnode/delete", form: [URLQueryItem(name: "uuid", value: uuid)])
    }

    func recordingTicketURL(for recording: SavedRecording) async throws -> URL {
        // Construct the DVR endpoint ourselves; never follow an arbitrary file
        // URL from the catalogue or send credentials to another origin.
        guard recording.uuid.count == 32, recording.uuid.allSatisfy({ $0.isHexDigit }), recording.canPlay else {
            throw AppError.message("recordingFileUnavailable")
        }
        let preview = Preview(id: -1, title: recording.name, path: "dvrfile/\(recording.uuid)", sourceState: "")
        let result = try await ticketURL(for: preview)
        guard result.path == (try streamURL(for: preview)).path, result.fragment == nil else { throw AppError.message("invalidTicket") }
        return result
    }
}

@MainActor
enum RecordingPolling {
    static func run(playbackInterval: Duration = .seconds(1), catalogueInterval: Duration = .seconds(30),
                    updatePlayback: () async -> Void, refreshCatalogue: () async -> Void) async {
        async let playback: Void = poll(every: playbackInterval, update: updatePlayback)
        // Activating the library already starts its first catalogue request.
        do { try await Task.sleep(for: catalogueInterval) } catch { return }
        await poll(every: catalogueInterval, update: refreshCatalogue)
        await playback
    }

    private static func poll(every interval: Duration, update: () async -> Void) async {
        while !Task.isCancelled {
            await update()
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }
}

@MainActor
final class RecordingLibrary: ObservableObject {
    private static let playbackMutedKey = "recordingPlaybackMuted"
    @Published private(set) var items = [SavedRecording]()
    @Published private(set) var localItems = [SavedRecording]()
    @Published private(set) var storageRoots = [RecordingStorage]()
    @Published private(set) var selected: SavedRecording?
    @Published private(set) var restoredSelectionID: String?
    @Published private(set) var loading = false
    @Published private(set) var configured = false
    @Published private(set) var opening = false
    @Published private(set) var playbackRequested = false
    @Published private(set) var error: AppError?
    @Published private(set) var playbackError: AppError?
    @Published private(set) var muted = true
    @Published private(set) var deletionCandidate: SavedRecording?
    @Published private(set) var deletingID: String?
    @Published private(set) var deletionError: AppError?
    @Published private(set) var commercialBreaks = [CommercialBreak]()
    @Published private(set) var commercialFileDuration: Double?
    private(set) var commercialsLoading = false
    private(set) var commercialsError: AppError?
    var didDelete: ((String) -> Void)?
    var didUpdateLocalProgress: ((RecordingProgress, String, String?) -> Void)?
    let playback = Playback()
    private var api: (any RecordingLibraryAPI)?
    private var active = false
    private var refreshing = false
    private var generation = UUID()
    private(set) var playRequest = UUID()
    @Published private(set) var cancelledEpisodePlayback: UUID?
    private let listCache = RecordingListCache()
    private let preferences: UserDefaults
    private let progressSync: RecordingProgressSync
    private let selectionPreferences: RecordingSelectionPreferences
    private var selectionScope: String?
    private var pendingSelectionID: String?
    private var progressSession: RecordingProgressSession?
    private var playbackRecovery = RecordingPlaybackRecovery()
    private var localURLs = [String: URL]()
    private var localScope: String?
    private var playingLocalURL: URL?
    let commercialPreferences: CommercialPreferences
    private var commercialsTask: Task<Void, Never>?
    private var commercialsRequest = UUID()
    private var commercialsChecked = Date.distantPast
    private var commercialSkip = CommercialSkipState()
    private var timelineEditing = false
    private var fileDurations = [String: Double]()
    private var fileDurationsTask: Task<Void, Never>?
    private var fileDurationsRequest = UUID()
    private var fileDurationsChecked = Date.distantPast
    private var fileDurationsEndpoint: CommercialEndpoint?

    init(commercialPreferences: CommercialPreferences? = nil, preferences: UserDefaults = .standard) {
        self.commercialPreferences = commercialPreferences ?? .shared
        self.preferences = preferences
        self.selectionPreferences = RecordingSelectionPreferences(defaults: preferences)
        self.progressSync = RecordingProgressSync(defaults: preferences)
        progressSync.onChange = { [weak self] in self?.objectWillChange.send() }
    }

    var progressError: AppError? { progressSync.error }
    var displayItems: [SavedRecording] {
        let remoteIDs = Set(items.map(\.id))
        return items + localItems.filter { !remoteIDs.contains($0.id) }
    }
    func setLocalRecordings(_ recordings: [(SavedRecording, URL?)], scope: String?) {
        let next = recordings.map(\.0)
        var urls = [String: URL]()
        for (item, url) in recordings { if let url { urls[item.id] = url } }
        guard next != localItems || urls != localURLs || scope != localScope else { return }
        localScope = scope; localURLs = urls; localItems = next
        listCache.invalidate()
        if let selected, !displayItems.contains(where: { $0.id == selected.id }) {
            stopPlayback()
        }
    }
    func hasLocalFile(_ recording: SavedRecording) -> Bool { localURLs[recording.id] != nil }
    func hasServerRecording(_ recording: SavedRecording) -> Bool { items.contains { $0.id == recording.id } }
    func isPlayingLocal(_ recording: SavedRecording) -> Bool { selected?.id == recording.id && playingLocalURL != nil }
    func progress(for recording: SavedRecording) -> RecordingProgress { progressSync.state(for: recording) }

    func canMarkSeen(_ recording: SavedRecording) -> Bool {
        active && api != nil && !loading && deletingID != recording.id && RecordingProgressOutbox.validUUID(recording.id) &&
            items.contains { $0.id == recording.id }
    }

    func markSeen(_ seen: Bool, for recording: SavedRecording) {
        guard canMarkSeen(recording) else { return }
        if selected?.id == recording.id {
            progressSession?.markManually(seen: seen, at: playback.positionSeconds)
        }
        saveCheckpoint(.init(position: 0, seen: seen, seenOverride: seen), for: recording, force: true)
    }

    func configure(_ api: (any RecordingLibraryAPI)?, scope: String? = nil) {
        setActive(false)
        let resolvedScope = api == nil ? nil : (scope ?? (api as? API).flatMap { SelectionStore.scope(for: $0.connection) })
        progressSync.configure(api, scope: resolvedScope)
        selectionScope = resolvedScope
        pendingSelectionID = nil
        self.api = api
        configured = api != nil
        fileDurations = [:]; fileDurationsChecked = .distantPast; fileDurationsEndpoint = nil
        listCache.invalidate()
        items = []; storageRoots = []; error = nil
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        if !value { checkpointProgress(force: true); progressSession = nil }
        active = value
        generation = UUID(); playRequest = UUID()
        fileDurationsTask?.cancel(); fileDurationsTask = nil; fileDurationsRequest = UUID()
        refreshing = false; loading = false; opening = false
        deletionCandidate = nil; deletingID = nil; deletionError = nil
        if value {
            pendingSelectionID = selectionScope.flatMap { selectionPreferences.load(scope: $0) }
            restoredSelectionID = nil
            Task { await refresh() }
        }
        else {
            clearCommercials()
            selected = nil; playbackError = nil
            playbackRequested = false
            playingLocalURL = nil
            playback.setMuted(true); playback.stop(); muted = true
        }
    }

    func refresh(background: Bool = false) async {
        guard active, let api, !refreshing, deletingID == nil else { return }
        refreshing = true
        if !background || items.isEmpty { loading = true }
        let token = generation
        let progressRevision = progressSync.revision
        defer { if token == generation { refreshing = false; if loading { loading = false } } }
        do {
            async let roots = try? api.recordingStorageRoots()
            let result = try await api.savedRecordings()
            let storage = await roots
            guard token == generation, deletingID == nil, !Task.isCancelled else { return }
            if let storage, storage != storageRoots {
                storageRoots = storage
                listCache.invalidate()
            }
            updateItems(result, progressRevision: progressRevision)
            loadFileDurations()
            loadCommercials()
            if error != nil { error = nil }
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            if !background || items.isEmpty { self.error = .context("recordingsUnavailable", .wrapping(error)) }
        }
    }

    var folderTree: RecordingFolderTree { RecordingFolderTree(items: items, storageRoots: storageRoots) }

    func listSnapshot(sort: RecordingSort, search: String) -> RecordingListSnapshot {
        listCache.snapshot(items: displayItems, storageRoots: storageRoots, sort: sort, search: search)
    }

    private func updateItems(_ result: [SavedRecording], progressRevision: Int? = nil) {
        // The grid also contains future timers. Keep recorded files and
        // recordings in progress, including partial files with errors.
        let existing = result.filter(\.isExisting)
        let ids = Set(existing.map(\.id))
        fileDurations = fileDurations.filter { ids.contains($0.key) }
        var unique = [String: SavedRecording]()
        for recording in existing where unique[recording.id] == nil {
            var item = recording
            item.fileDuration = fileDurations[item.id] ?? item.fileDuration
            unique[item.id] = item
        }
        let updated = unique.values.sorted {
            ($0.start ?? 0) == ($1.start ?? 0) ? $0.id < $1.id : ($0.start ?? 0) > ($1.start ?? 0)
        }
        if updated != items {
            listCache.invalidate()
            items = updated
        }
        progressSync.merge(displayItems, since: progressRevision ?? progressSync.revision)
        restoreSelectionIfAvailable()
        if let selected {
            if let fresh = items.first(where: { $0.id == selected.id }) {
                if playbackRequested && !fresh.canPlay && playingLocalURL == nil {
                    stopPlayback()
                    playbackError = .message("recordingFileUnavailable")
                }
                if fresh != selected { self.selected = fresh }
            } else if let local = localItems.first(where: { $0.id == selected.id }) {
                if !playbackRequested { self.selected = local }
            } else {
                stopPlayback()
                playbackError = .message("recordingFileUnavailable")
            }
        }
    }

    private func restoreSelectionIfAvailable() {
        guard selected == nil, let id = pendingSelectionID,
              let item = items.first(where: { $0.id == id }) else { return }
        pendingSelectionID = nil
        let progress = progressSync.state(for: item)
        guard !progress.seen || progress.position > 0 else {
            if let selectionScope { selectionPreferences.save(nil, scope: selectionScope) }
            return
        }
        selected = item
        restoredSelectionID = item.id
    }

    private func rememberSelection(_ id: String?) {
        pendingSelectionID = nil
        restoredSelectionID = nil
        if let selectionScope { selectionPreferences.save(id, scope: selectionScope) }
    }

    func didRevealRestoredSelection(_ id: String) {
        if restoredSelectionID == id { restoredSelectionID = nil }
    }

    func canDelete(_ recording: SavedRecording) -> Bool {
        active && api != nil && !loading && deletingID == nil && recording.canDelete &&
            items.first(where: { $0.id == recording.id })?.canDelete == true
    }

    func requestDeletion(_ recording: SavedRecording) {
        guard canDelete(recording) else { return }
        deletionError = nil
        deletionCandidate = recording
    }

    func cancelDeletion() { deletionCandidate = nil }
    func dismissDeletionError() { deletionError = nil }

    @discardableResult func confirmDeletion() -> Task<Void, Never>? {
        guard let recording = deletionCandidate, canDelete(recording), let api else {
            deletionCandidate = nil
            return nil
        }
        deletionCandidate = nil
        deletingID = recording.id
        deletionError = nil
        let token = generation
        return Task {
            defer { if token == generation { deletingID = nil } }
            do {
                let catalogue = try await api.savedRecordings()
                guard token == generation, active, !Task.isCancelled else { return }
                if let fresh = catalogue.first(where: { $0.id == recording.id }) {
                    guard fresh.canDelete else { throw AppError.message("recordingDeleteChanged") }
                    try await api.deleteRecording(uuid: recording.id)
                    guard token == generation, active else { return }
                    let remaining = try await api.savedRecordings()
                    guard token == generation, active else { return }
                    guard !remaining.contains(where: { $0.id == recording.id }) else {
                        throw AppError.message("recordingDeleteUnconfirmed")
                    }
                    finishDeletion(recording, catalogue: remaining)
                } else {
                    // Another client has already removed this entry.
                    finishDeletion(recording, catalogue: catalogue)
                }
            } catch {
                guard token == generation, active else { return }
                deletionError = .context("recordingDeleteFailed", .wrapping(error))
            }
        }
    }

    private func finishDeletion(_ recording: SavedRecording, catalogue: [SavedRecording]) {
        if selected?.id == recording.id { stopPlayback(); playbackError = nil }
        if let selectionScope, selectionPreferences.load(scope: selectionScope) == recording.id {
            rememberSelection(nil)
        }
        didDelete?(recording.id)
        updateItems(catalogue)
        error = nil
    }

    func reveal(_ recording: SavedRecording, fromServer: Bool) {
        guard active, recording.isExisting else { return }
        // A notification can arrive before the first library refresh finishes.
        if fromServer && !items.contains(recording) { updateItems(items.filter { $0.id != recording.id } + [recording]) }
        select(recording)
        restoredSelectionID = recording.id
    }

    func select(_ recording: SavedRecording?) {
        guard active else { return }
        if let recording, !displayItems.contains(where: { $0.id == recording.id }) { return }
        guard selected?.id != recording?.id else { return }
        rememberSelection(recording?.id)
        stopPlayback()
        playback.setMuted(true); muted = true
        playbackError = nil
        selected = recording
        loadCommercials()
    }

    func play(_ recording: SavedRecording, fromBeginning: Bool = false, local: Bool = false, preserveSource: Bool = false,
              recoveryPosition: Double? = nil) async {
        let localURL = local ? localURLs[recording.id] : (preserveSource && selected?.id == recording.id ? playingLocalURL : nil)
            ?? (!hasServerRecording(recording) || !recording.canPlay ? localURLs[recording.id] : nil)
        guard active, (recording.canPlay || localURL != nil), deletingID != recording.id,
              localURL != nil || (!local && api != nil) else { return }
        if recoveryPosition == nil { playbackRecovery = RecordingPlaybackRecovery() }
        rememberSelection(recording.id)
        checkpointProgress(force: true)
        progressSession = nil
        playRequest = UUID()
        let request = playRequest, token = generation
        if selected?.id != recording.id { clearCommercials() }
        commercialSkip = CommercialSkipState()
        selected = recording; playbackError = nil; opening = true
        loadCommercials()
        playbackRequested = true
        playback.stop()
        playingLocalURL = localURL
        let subtitles = SubtitleSource.recording(server: recording.offlineSeriesScope ?? selectionScope ?? localScope,
                                                id: recording.offlineRecordingID ?? recording.id)
        defer { if request == playRequest, token == generation { opening = false } }
        if let localURL {
            guard FileManager.default.fileExists(atPath: localURL.path) else {
                playbackError = .message("offlineMissing"); return
            }
            restorePlaybackMute()
            let progress = progressSync.state(for: recording)
            progressSession = RecordingProgressSession(uuid: recording.id, running: false, fromBeginning: fromBeginning)
            playback.start(url: localURL, key: "offline/\(recording.id)", resumeAt: recoveryPosition ?? (fromBeginning ? 0 : Double(progress.position)),
                           subtitlesFor: subtitles)
            return
        }
        guard let api else { return }
        do {
            // Flush a previous session of this same recording before fetching
            // its resume point. A pending local checkpoint also works offline.
            await progressSync.flush()
            let progressRevision = progressSync.revision
            if let fresh = try? await api.recordingProgress(uuid: recording.id), request == playRequest, token == generation {
                progressSync.accept(fresh, uuid: recording.id, since: progressRevision)
                var updated = recording
                updated.playposition = fresh.playposition; updated.playcount = fresh.playcount; updated.watched = fresh.watched
                selected = updated
            }
            guard request == playRequest, token == generation, active else { return }
            let url = try await api.recordingTicketURL(for: recording)
            guard request == playRequest, token == generation, active, !Task.isCancelled else { return }
            restorePlaybackMute()
            let progress = progressSync.state(for: selected ?? recording)
            progressSession = RecordingProgressSession(uuid: recording.id, running: recording.isRunning, fromBeginning: fromBeginning)
            playback.start(url: url, key: "recording/\(recording.id)", resumeAt: recoveryPosition ?? (fromBeginning ? 0 : Double(progress.position)),
                           subtitlesFor: subtitles)
        } catch {
            guard request == playRequest, token == generation, !Task.isCancelled else { return }
            playbackError = .context("recordingPlaybackFailed", .wrapping(error))
        }
    }

    func stopPlayback() {
        clearCommercials()
        checkpointProgress(force: true); progressSession = nil
        playRequest = UUID(); opening = false; selected = nil
        playbackRequested = false
        playingLocalURL = nil
        playback.stop()
    }

    func silenceForTVWindow() {
        guard playbackRequested, !muted else { return }
        muted = true
        playback.setMuted(true)
    }

    func toggleMute() {
        guard selected != nil, playbackRequested else { return }
        muted.toggle(); playback.setMuted(muted)
        preferences.set(muted, forKey: Self.playbackMutedKey)
    }

    private func restorePlaybackMute() {
        muted = preferences.bool(forKey: Self.playbackMutedKey)
        playback.setMuted(muted)
    }

    func togglePause() {
        guard let selected, (selected.canPlay || hasLocalFile(selected)), !opening else { return }
        if !playbackRequested || playback.ended || playback.failed || playbackError != nil { Task { await play(selected, preserveSource: true) } }
        else { playback.togglePaused(); checkpointProgress(force: true) }
    }

    var openLive: ((String) -> Bool)?
    var liveChannel: String? {
        guard let selected, selected.isRunning || progressSession?.running == true,
              playingLocalURL == nil, let channel = selected.channel, !channel.isEmpty else { return nil }
        return channel
    }

    @discardableResult func returnToLive() -> Bool {
        guard let channel = liveChannel else { return false }
        return openLive?(channel) == true
    }

    func updatePlayback() async {
        let request = playRequest
        await playback.updateTimeline(fallbackDuration: commercialFileDuration ?? selected?.recordedDuration ?? 0)
        guard request == playRequest else { return }
        let sample = RecordingPlaybackSample(position: playback.positionSeconds, duration: playback.durationSeconds,
            playing: playback.isPlaying, paused: playback.isPaused, ended: playback.ended,
            failed: playback.failed || playback.resumeFailed, restoring: playback.restoringPosition || playback.resumeFailed)
        let atLiveEdge = selected?.liveDelay(position: sample.position, now: Date()).map { $0 <= 10 } ?? false
        if sample.ended, !sample.failed, !sample.restoring, (!sample.prematurelyEnded || atLiveEdge),
           preferences.bool(forKey: "returnLiveAfterRecording"), returnToLive() { return }
        if await recoverPlaybackIfNeeded(sample) { return }
        if commercialPreferences.automatic, commercialsError == nil, !commercialsLoading, !timelineEditing,
           playbackRequested, !opening, playback.isPlaying, !playback.isPaused,
           !playback.ended, !playback.failed, !playback.restoringPosition, !playback.resumeFailed, playback.canSeek,
           let target = commercialSkip.target(position: playback.positionSeconds, duration: playback.durationSeconds,
                                              breaks: commercialBreaks, automatic: true) {
            playback.seek(to: target)
            checkpointProgress(force: true)
        }
        checkpointProgress(force: false)
        progressSync.retry()
    }

    @discardableResult func recoverPlaybackIfNeeded(_ sample: RecordingPlaybackSample, now: Date = Date()) async -> Bool {
        guard playbackRequested, !opening, playingLocalURL == nil, let selected,
              let position = playbackRecovery.observe(sample, requestFailed: playbackError != nil, now: now) else { return false }
        // An interrupted sample is not a completion signal. Keep its last
        // known position before asking TVHeadend for a fresh ticket.
        if let checkpoint = progressSession?.checkpoint(.init(position: playbackRecovery.lastPosition,
            duration: 0, paused: true), force: true) {
            progressSync.enqueue(checkpoint, for: selected, force: true)
        }
        await play(selected, preserveSource: true, recoveryPosition: position)
        return true
    }

    func nextEpisodeAtEnd(sort: RecordingSort) -> SavedRecording? {
        guard active, playbackRequested, !opening, playback.ended, !playback.failed, playbackError == nil,
              !playbackInterrupted, !playback.restoringPosition, !playback.resumeFailed, let selected, !selected.isRunning else { return nil }
        return listSnapshot(sort: sort, search: "").catalogue.series.next(after: selected.id, seen: { progress(for: $0).seen },
            available: { hasLocalFile($0) || (api != nil && $0.canPlay) })
    }

    func cancelNextEpisode() { cancelledEpisodePlayback = playRequest }

    func playNextEpisode(_ id: String, after request: UUID, sort: RecordingSort) {
        // Selecting the next item dismisses the countdown and cancels its view task.
        // The player owns the request from here, including ticket retrieval.
        Task {
            guard request == playRequest, let next = nextEpisodeAtEnd(sort: sort), next.id == id else { return }
            let preferLocal = playingLocalURL != nil && hasLocalFile(next)
            await play(next, local: preferLocal)
        }
    }

    var playbackInterrupted: Bool {
        RecordingPlaybackSample(position: playback.positionSeconds, duration: playback.durationSeconds,
                                ended: playback.ended).prematurelyEnded
    }

    private func checkpointProgress(force: Bool) {
        guard let selected, !opening, progressSession?.uuid == selected.id else { return }
        let sample = RecordingPlaybackSample(position: playback.positionSeconds, duration: playback.durationSeconds,
            playing: playback.isPlaying, paused: playback.isPaused, ended: playback.ended, failed: playback.failed,
            restoring: playback.restoringPosition || playback.resumeFailed)
        if let checkpoint = progressSession?.checkpoint(sample, force: force) { saveCheckpoint(checkpoint, for: selected, force: force) }
    }

    private func saveCheckpoint(_ checkpoint: RecordingCheckpoint, for item: SavedRecording, force: Bool) {
        if hasLocalFile(item) {
            let progress = checkpoint.applying(to: progress(for: item))
            didUpdateLocalProgress?(progress, item.id, localScope)
            if !hasServerRecording(item) {
                progressSync.accept(progress, uuid: item.id, since: progressSync.revision)
                // Keep a checkpoint for a temporarily disconnected server. Detached
                // downloads have no server DVR entry to update.
                if item.id.hasPrefix("local-only:") { return }
            }
        }
        progressSync.enqueue(checkpoint, for: item, force: force)
    }

    func retryProgressSync() async { await progressSync.flush() }

    func openScrubPreview(for request: UUID) async -> RecordingPreviewSource.Frame? {
        guard active, request == playRequest, !Task.isCancelled, playback.hasVideo, let selected else { return nil }
        let url: URL?
        if let playingLocalURL { url = playingLocalURL }
        else { url = try? await api?.recordingTicketURL(for: selected) }
        guard let url, request == playRequest, !Task.isCancelled else { return nil }
        let decoder = RecordingPreviewDecoder(url: url, estimated: playback.timelineEstimated)
        return { [weak self] seconds, duration in
            guard self?.playRequest == request, !Task.isCancelled else { return nil }
            let frame = await decoder.image(at: seconds, duration: duration)
            return self?.playRequest == request && !Task.isCancelled ? frame : nil
        }
    }

    func seekPlayback(to seconds: Double) {
        guard playback.canSeek else { return }
        commercialSkip.userSeek(to: seconds, breaks: commercialBreaks)
        playback.seek(to: seconds)
        if seconds < 1 { progressSession?.fromBeginning = true }
    }

    func savePlaybackPosition() { checkpointProgress(force: true) }
    func setTimelineEditing(_ editing: Bool) { timelineEditing = editing }

    var canSkipCommercial: Bool {
        playbackRequested && !opening && commercialsError == nil && !commercialsLoading &&
            playback.canSeek && !playback.restoringPosition &&
            commercialBreaks.contains { $0.contains(playback.positionSeconds) }
    }

    func skipCommercial() {
        guard canSkipCommercial,
              let target = commercialSkip.target(position: playback.positionSeconds, duration: playback.durationSeconds,
                                                 breaks: commercialBreaks, automatic: false) else { return }
        playback.seek(to: target)
        checkpointProgress(force: true)
    }

    private func clearCommercials() {
        commercialsTask?.cancel(); commercialsTask = nil
        commercialsRequest = UUID(); commercialsChecked = .distantPast
        if !commercialBreaks.isEmpty { commercialBreaks = [] }
        if commercialFileDuration != nil { commercialFileDuration = nil }
        commercialsLoading = false; commercialsError = nil
        commercialSkip = CommercialSkipState()
        timelineEditing = false
    }

    /// A single metadata sync supplies all file clocks; never open each video
    /// just to measure it. Keep the normal three-second HTTP refresh responsive.
    @discardableResult func loadFileDurations(force: Bool = false) -> Task<Void, Never>? {
        guard active, let api, !items.isEmpty else { return nil }
        let connection = (api as? API)?.connection ?? Connection(address: "http://localhost:9981", username: "", password: "")
        guard let endpoint = try? commercialPreferences.endpoint(for: connection) else { return nil }
        let changedEndpoint = endpoint != fileDurationsEndpoint
        guard force || changedEndpoint || (fileDurationsTask == nil && Date().timeIntervalSince(fileDurationsChecked) >= 60) else { return nil }
        fileDurationsTask?.cancel()
        fileDurationsRequest = UUID()
        let request = fileDurationsRequest, token = generation, recordings = items
        fileDurationsEndpoint = endpoint
        let task = Task {
            do {
                let values = try await api.recordingFileDurations(for: recordings, endpoint: endpoint)
                guard !Task.isCancelled, token == generation, request == fileDurationsRequest else { return }
                applyFileDurations(values)
            } catch {
                // Missing HTSP access must not prevent browsing HTTP recordings.
            }
            guard token == generation, request == fileDurationsRequest else { return }
            fileDurationsChecked = Date(); fileDurationsTask = nil
        }
        fileDurationsTask = task
        return task
    }

    private func applyFileDurations(_ values: [String: Double]) {
        let ids = Set(items.map(\.id))
        let valid = values.filter { ids.contains($0.key) && $0.value.isFinite && $0.value > 0 }
        guard valid.contains(where: { fileDurations[$0.key] != $0.value }) else { return }
        fileDurations.merge(valid) { _, fresh in fresh }
        listCache.invalidate()
        items = items.map { original in
            var item = original
            item.fileDuration = fileDurations[item.id] ?? item.fileDuration
            return item
        }
        if let id = selected?.id { selected = items.first { $0.id == id } }
    }

    @discardableResult func loadCommercials(force: Bool = false) -> Task<Void, Never>? {
        guard active, let api, let selected, selected.canPlay,
              force || (!commercialsLoading && Date().timeIntervalSince(commercialsChecked) >= 60) else { return nil }
        commercialsTask?.cancel()
        commercialsRequest = UUID()
        let request = commercialsRequest, token = generation
        commercialsLoading = true; commercialsError = nil
        if force && !commercialBreaks.isEmpty { commercialBreaks = [] }
        let connection = (api as? API)?.connection ?? Connection(address: "http://localhost:9981", username: "", password: "")
        let endpoint: CommercialEndpoint
        do { endpoint = try commercialPreferences.endpoint(for: connection) }
        catch {
            commercialsLoading = false; commercialsError = .wrapping(error); return nil
        }
        let task = Task {
            do {
                let values = try await api.commercialData(for: selected, endpoint: endpoint)
                guard !Task.isCancelled, token == generation, request == commercialsRequest,
                      self.selected?.id == selected.id else { return }
                let breaks = CommercialBreak.normalized(values.breaks)
                let duration = values.fileDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                if commercialBreaks != breaks { commercialBreaks = breaks }
                if commercialFileDuration != duration { commercialFileDuration = duration }
                if let commercialFileDuration { applyFileDurations([selected.id: commercialFileDuration]) }
            } catch {
                guard !Task.isCancelled, token == generation, request == commercialsRequest,
                      self.selected?.id == selected.id else { return }
                commercialsError = .wrapping(error)
            }
            guard request == commercialsRequest, token == generation else { return }
            commercialsLoading = false; commercialsChecked = Date()
            commercialsTask = nil
        }
        commercialsTask = task
        return task
    }

    var needsTerminationSync: Bool { progressSession != nil || progressSync.hasPendingChanges }

    func prepareForTermination() async {
        await updatePlayback()
        checkpointProgress(force: true)
        progressSession = nil
        await progressSync.flush()
    }
}
