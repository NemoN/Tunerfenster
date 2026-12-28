import Combine
import UserNotifications

enum RecordingNotice: String, CaseIterable {
    case started, completed, error, conflict
    var title: String { L10n.text("recordingNotice_" + rawValue) }
}

/// A first successful snapshot establishes the baseline. Only changes seen after
/// that point can generate a notification, independently for each DVR account.
struct RecordingNoticeHistory {
    private struct Entry {
        var running = false
        var terminal = false
        var reportedError = false
    }
    private var entries = [String: Entry]()
    private(set) var lastSnapshot: Date?

    mutating func update(_ recordings: [SavedRecording], at date: Date) -> [(SavedRecording, RecordingNotice)] {
        var changes = [(SavedRecording, RecordingNotice)]()
        var next = [String: Entry]()
        for item in recordings where RecordingProgressOutbox.validUUID(item.id) && next[item.id] == nil {
            let previous = entries[item.id]
            var state = previous ?? Entry()
            let status = item.sched_status
            let ended = status?.hasPrefix("completed") == true
            let failed = item.hasError
            let stop = item.stop_real ?? item.stop
            let recent = previous != nil || stop.map { $0 >= (lastSnapshot?.timeIntervalSince1970 ?? 0) } == true
            if status == "scheduled" { state = Entry() }
            if lastSnapshot != nil && !state.terminal {
                if item.isRunning && !state.running { changes.append((item, .started)) }
                if failed && !state.reportedError && (item.isRunning || recent) { changes.append((item, .error)) }
                if ended && !failed && recent { changes.append((item, .completed)) }
            }
            state.running = state.running || item.isRunning
            state.terminal = state.terminal || ended
            state.reportedError = state.reportedError || failed
            next[item.id] = state
        }
        entries = next
        lastSnapshot = date
        return changes
    }
}

@MainActor
final class RecordingNotifications: ObservableObject {
    static let shared = RecordingNotifications()
    nonisolated static let category = "recordingStatus"
    private static let preferenceKey = "recordingNotificationEvents"
    private let defaults: UserDefaults
    private let center: any ProgrammeNotificationScheduling
    @Published private(set) var enabled: Set<RecordingNotice>
    @Published private(set) var requestingPermission = false
    @Published var openRequest: OpenRequest?
    @Published var planningSelection: RecordingNoticeTarget?
    var showMainWindow: (() -> Void)?

    struct OpenRequest: Equatable {
        let target: RecordingNoticeTarget
        let id = UUID()
    }

    private struct ServerState {
        let account: String
        var history = RecordingNoticeHistory()
        var warned = Set<String>()
        var pending = [UNNotificationRequest]()
    }
    private var states = [String: ServerState]()
    private weak var fleet: ServerFleet?
    private var polling: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, center: (any ProgrammeNotificationScheduling)? = nil) {
        self.defaults = defaults
        self.center = center ?? SystemProgrammeNotifications()
        enabled = Set((defaults.stringArray(forKey: Self.preferenceKey) ?? []).compactMap(RecordingNotice.init(rawValue:)))
    }

    func setEnabled(_ notice: RecordingNotice, to value: Bool) async throws {
        if value {
            guard !enabled.contains(notice), !requestingPermission else { return }
            requestingPermission = true
            defer { requestingPermission = false }
            do {
                guard try await center.authorize() else { throw AppError.message("recordingNoticeDenied") }
            } catch let error as UNError where error.code == .notificationsNotAllowed {
                throw AppError.message("recordingNoticeDenied")
            }
            enabled.insert(notice)
        } else {
            enabled.remove(notice)
            for server in Array(states.keys) {
                states[server]?.pending.removeAll { $0.content.userInfo["event"] as? String == notice.rawValue }
            }
        }
        defaults.set(enabled.map(\.rawValue), forKey: Self.preferenceKey)
        updatePolling()
    }

    func start(fleet: ServerFleet) {
        self.fleet = fleet
        updatePolling()
    }

    private func updatePolling() {
        guard !enabled.isEmpty else {
            polling?.cancel()
            polling = nil
            states.removeAll()
            return
        }
        guard fleet != nil, polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let fleet = self.fleet else { return }
                await self.refresh(fleet)
                do { try await Task.sleep(for: .seconds(fleet.ready ? 10 : 1)) } catch { return }
            }
        }
    }

    func refresh(_ fleet: ServerFleet) async {
        guard fleet.ready, !enabled.isEmpty else { return }
        let sources = fleet.recordingSources
        states = states.filter { id, state in
            sources.contains { $0.id == id && RecordingNoticeTarget.account(for: $0) == state.account }
        }
        await withTaskGroup(of: Void.self) { group in
            for source in sources {
                guard let api = source.api, !api.connection.isRemote,
                      SelectionStore.scope(for: api.connection) == source.localScope else { continue }
                group.addTask { await self.poll(source, api: api, fleet: fleet) }
            }
        }
    }

    private func poll(_ source: RecordingServerSource, api: API, fleet: ServerFleet) async {
        let started = Date()
        // The DVR grid includes timers, running recordings and failed entries.
        // Leave descriptions, artwork and file lists out of background requests.
        let fields = "uuid,sched_status,disp_title,channelname,status,stop,stop_real" +
            (enabled.contains(.conflict) ? ",channel,start,start_real,start_extra,stop_extra" : "")
        let since = states[source.id]?.history.lastSnapshot ?? started
        let cutoff = Int(since.addingTimeInterval(-86_400).timeIntervalSince1970)
        let filter = #"[{"field":"stop_real","type":"numeric","comparison":"gt","value":\#(cutoff)}]"#
        let query = [URLQueryItem(name: "list", value: fields), URLQueryItem(name: "filter", value: filter)]
        guard let items: [SavedRecording] = try? await api.all("dvr/entry/grid", query: query),
              !Task.isCancelled, fleet.recordingSources.contains(where: {
                  $0.id == source.id && $0.api === api && $0.localScope == source.localScope
              }) else { return }
        await receive(items, from: source, at: started)
    }

    func receive(_ items: [SavedRecording], from source: RecordingServerSource, at date: Date) async {
        guard !enabled.isEmpty, let account = RecordingNoticeTarget.account(for: source) else { return }
        var state = states[source.id].flatMap { $0.account == account ? $0 : nil } ?? ServerState(account: account)
        var notices = state.history.update(items, at: date)
        if enabled.contains(.conflict) {
            let jobs = items.filter { $0.sched_status == "scheduled" || $0.isRunning }
            let plan = RecordingForecast(jobs, routes: source.reception.routes(), now: date, megabits: 0)
            let upcoming = plan.slots.filter {
                plan.conflicts.contains($0.id) && !$0.item.isRunning && $0.interval.start.timeIntervalSince(date) <= 3600
            }
            for slot in upcoming where !state.warned.contains(slot.id) { notices.append((slot.item, .conflict)) }
            state.warned = Set(upcoming.map(\.id))
        }
        for (item, notice) in notices where enabled.contains(notice) {
            let target = RecordingNoticeTarget(serverID: source.id, account: account, recordingID: item.id,
                                               planning: notice == .conflict ? true : nil)
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.subtitle = item.programmeTitle
            content.body = [item.channelname, source.name, notice == .error ? item.failureReason : nil]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            content.categoryIdentifier = Self.category
            content.sound = .default
            guard let data = try? JSONEncoder().encode(target) else { continue }
            content.userInfo = ["recording": data, "event": notice.rawValue]
            let id = "dvr/\(source.id)/\(account)/\(item.id)/\(notice.rawValue)"
            state.pending.removeAll { $0.identifier == id }
            state.pending.append(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
        states[source.id] = state
        for request in state.pending {
            guard !Task.isCancelled, states[source.id]?.pending.contains(where: { $0 === request }) == true else { continue }
            do {
                try await center.add(request)
            } catch let error as UNError where error.code == .notificationsNotAllowed {
                // Permission can be revoked while the application is open.
            } catch { continue } // Retry transient delivery failures on the next snapshot.
            states[source.id]?.pending.removeAll { $0 === request }
        }
    }

    func open(_ data: Data) {
        guard let target = try? JSONDecoder().decode(RecordingNoticeTarget.self, from: data),
              RecordingProgressOutbox.validUUID(target.recordingID) else { return }
        openRequest = OpenRequest(target: target)
        showMainWindow?()
    }
}
