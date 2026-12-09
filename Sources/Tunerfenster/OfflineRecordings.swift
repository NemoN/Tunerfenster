import Foundation
import Combine

struct OfflineRecording: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let channel: String?
    let date: Date?
    let filename: String
    let duration: Double
    var seriesTitle: String?
    var episode: String?
    var subtitle: String?
    var progress: RecordingProgress?
}

private final class LocalDownloadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let origin: URL
    init(origin: URL) { self.origin = origin }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port,
              url.user == nil, url.password == nil else { completionHandler(nil); return }
        completionHandler(request)
    }
}

@MainActor
final class OfflineRecordings: ObservableObject {
    static let shared = OfflineRecordings()
    @Published private(set) var items = [OfflineRecording]()
    @Published private(set) var availableIDs = Set<String>()
    @Published private(set) var downloadingID: String?
    @Published private(set) var downloadingName: String?
    @Published private(set) var error: AppError?
    private let folder: URL
    private let index: URL
    private let trash: (URL) throws -> Void
    private var task: Task<Void, Never>?

    init(root: URL? = nil, trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        let base = root ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first!
        folder = base.appendingPathComponent("Tunerfenster", isDirectory: true)
        index = folder.appendingPathComponent("recordings.json")
        self.trash = trash
        if let data = try? Data(contentsOf: index), let entries = try? JSONDecoder().decode([OfflineRecording].self, from: data) {
            items = entries.filter { Self.validFilename($0.filename) }
        }
        refreshAvailability()
    }

    static func validFilename(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value == URL(fileURLWithPath: value).lastPathComponent && !value.contains("/")
    }
    func fileURL(for item: OfflineRecording) -> URL? {
        guard Self.validFilename(item.filename) else { return nil }
        return folder.appendingPathComponent(item.filename, isDirectory: false)
    }
    private func identity(_ item: SavedRecording, api: API) -> String {
        (SelectionStore.scope(for: api.connection) ?? "") + "\n" + item.id
    }
    func isAvailable(recordingID: String, scope: String?) -> Bool {
        if recordingID.hasPrefix("local-only:"), let item = item(recordingID: recordingID, scope: scope) {
            return availableIDs.contains(item.id)
        }
        guard let scope else { return false }
        return availableIDs.contains(scope + "\n" + recordingID)
    }
    func item(recordingID: String, scope: String?) -> OfflineRecording? {
        if recordingID.hasPrefix("local-only:") {
            let filename = String(recordingID.dropFirst("local-only:".count))
            return items.first { $0.filename == filename }
        }
        guard let scope else { return nil }
        return items.first { $0.id == scope + "\n" + recordingID }
    }
    private func recording(_ local: OfflineRecording, id: String) -> (SavedRecording, URL?) {
        let available = availableIDs.contains(local.id)
        let recording = SavedRecording(uuid: id, disp_title: local.title, disp_subtitle: local.subtitle, channelname: local.channel,
                                       start: local.date?.timeIntervalSince1970, duration: local.duration,
                                       filesize: available ? 1 : 0, episode_disp: local.episode,
                                       offlineRecordingID: local.id.components(separatedBy: "\n").last,
                                       offlineSeriesScope: id.hasPrefix("local-only:") ? local.id.components(separatedBy: "\n").dropLast().joined(separator: "\n") : nil,
                                       offlineSeriesTitle: local.seriesTitle, sched_status: "completed", playposition: local.progress?.playposition,
                                       playcount: local.progress?.playcount, watched: local.progress?.watched)
        return (recording, available ? fileURL(for: local) : nil)
    }
    func unmatchedRecordings(knownScopes: Set<String>) -> [(SavedRecording, URL?)] {
        items.filter { local in !knownScopes.contains { local.id.hasPrefix($0 + "\n") } }
            .map { recording($0, id: "local-only:" + $0.filename) }
    }
    func localRecordings(scope: String?) -> [(SavedRecording, URL?)] {
        guard let scope else { return [] }
        let prefix = scope + "\n"
        return items.compactMap { local in
            guard local.id.hasPrefix(prefix) else { return nil }
            let id = String(local.id.dropFirst(prefix.count))
            guard RecordingProgressOutbox.validUUID(id) else { return nil }
            return recording(local, id: id)
        }
    }
    func saveProgress(_ progress: RecordingProgress, recordingID: String, scope: String?) {
        guard let local = item(recordingID: recordingID, scope: scope),
              let index = items.firstIndex(where: { $0.id == local.id }), items[index].progress != progress else { return }
        var updated = items
        updated[index].progress = progress
        do {
            try JSONEncoder().encode(updated).write(to: self.index, options: .atomic)
            items = updated
        } catch { self.error = .context("offlineProgressFailed", .wrapping(error)) }
    }

    func remove(_ item: OfflineRecording) throws {
        guard items.contains(where: { $0.id == item.id }), let url = fileURL(for: item) else { return }
        let previous = items
        items.removeAll { $0.id == item.id }
        do {
            try saveIndex()
            if FileManager.default.fileExists(atPath: url.path) {
                try trash(url)
            }
        } catch {
            items = previous
            try? saveIndex()
            refreshAvailability()
            throw error
        }
        refreshAvailability()
    }
    func refreshAvailability() {
        let available = Set(items.compactMap { item -> String? in
            guard let url = fileURL(for: item) else { return nil }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
            return item.id
        })
        if available != availableIDs { availableIDs = available }
    }
    func canDownload(_ item: SavedRecording, api: API) -> Bool {
        downloadingID == nil && item.canPlay && !item.isRunning && RecordingProgressOutbox.validUUID(item.id) &&
            !items.contains { $0.id == identity(item, api: api) }
    }
    func start(_ recording: SavedRecording, api: API) {
        guard canDownload(recording, api: api) else { return }
        downloadingID = recording.id; downloadingName = recording.name; error = nil
        task = Task {
            do {
                let url = try await api.recordingTicketURL(for: recording)
                guard let origin = api.connection.baseURL, url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port else { throw AppError.message("invalidTicket") }
                let delegate = LocalDownloadDelegate(origin: origin)
                let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
                defer { session.invalidateAndCancel() }
                let (temporary, response) = try await session.download(from: url)
                guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw AppError.message("offlineDownloadFailed") }
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let originalExtension = (recording.filename ?? "").split(separator: ".").last.map(String.init) ?? ""
                let fileExtension = (1...5).contains(originalExtension.count) && originalExtension.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) ? originalExtension : "ts"
                let name = "\(UUID().uuidString).\(fileExtension)"
                let destination = folder.appendingPathComponent(name)
                try FileManager.default.moveItem(at: temporary, to: destination)
                let item = OfflineRecording(id: identity(recording, api: api), title: recording.name, channel: recording.channelname,
                                            date: recording.start.map(Date.init(timeIntervalSince1970:)), filename: name,
                                            duration: recording.recordedDuration, seriesTitle: recording.seriesTitle, episode: recording.episode_disp,
                                            subtitle: recording.subtitleText, progress: recording.progress)
                items.append(item)
                do { try saveIndex() }
                catch { items.removeAll { $0.id == item.id }; try? FileManager.default.removeItem(at: destination); throw error }
                refreshAvailability()
            } catch {
                if !Task.isCancelled { self.error = .context("offlineDownloadFailed", .wrapping(error)) }
            }
            downloadingID = nil; downloadingName = nil; task = nil
        }
    }
    func cancel() { task?.cancel() }
    func setError(_ error: AppError) { self.error = error }
    func clearError() { error = nil }
    private func saveIndex() throws {
        let data = try JSONEncoder().encode(items)
        try data.write(to: index, options: .atomic)
    }
}
