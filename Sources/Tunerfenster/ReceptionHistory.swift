import Foundation
import Combine
import UserNotifications

struct ReceptionPoint: Codable, Identifiable, Sendable {
    let time: Date
    let tuner: String
    let busy: Bool
    let signal: Double?
    let snr: Double?
    let signalUnit: String
    let snrUnit: String
    let mbps: Double?
    let cc: Int?
    let outage: Bool
    var frequency: Double?
    var mux: String?
    var channels: [String]?
    var freeBytes: Int64?
    var continuityLoss: Bool?
    var problem: Bool { outage || continuityLoss == true }
    var id: String { "\(time.timeIntervalSince1970)/\(tuner)" }

    init(_ input: Input, at time: Date, previous: Self?) {
        self.time = time
        tuner = input.input
        busy = (input.subs ?? 0) > 0
        func measure(_ value: Double?, _ scale: Int?, unit: String) -> (Double?, String) {
            guard let value, value.isFinite else { return (nil, "") }
            if scale == 1 { return (min(100, max(0, value * 100 / 65535)), "%") }
            if scale == 2 { return (value / 1000, unit) }
            return (nil, "")
        }
        (signal, signalUnit) = measure(input.signal, input.signal_scale, unit: "dBm")
        (snr, snrUnit) = measure(input.snr, input.snr_scale, unit: "dB")
        mbps = input.bps.flatMap { $0.isFinite && $0 >= 0 ? $0 / 1e6 : nil }
        cc = input.cc.flatMap { $0 >= 0 ? $0 : nil }
        if let cc, let old = previous?.cc, busy, previous?.busy == true { continuityLoss = cc > old }
        outage = busy && mbps == 0 && previous?.busy == true && previous?.mbps == 0 &&
            time.timeIntervalSince(previous?.time ?? .distantPast) <= 150
    }

    var csv: String {
        let safe = tuner.replacingOccurrences(of: "\"", with: "\"\"")
        let prefix = "=+-@\t\r".contains(safe.first ?? " ") ? "'" : ""
        let name = "\"" + prefix + safe + "\""
        var values: [String] = [time.ISO8601Format(), name, busy ? "1" : "0"]
        values.append(signal.map { String($0) } ?? "")
        values.append(signalUnit)
        values.append(snr.map { String($0) } ?? "")
        values.append(snrUnit)
        values.append(mbps.map { String($0) } ?? "")
        values.append(cc.map { String($0) } ?? "")
        values.append(outage ? "1" : "0")
        return values.joined(separator: ",")
    }
}

@MainActor
final class ReceptionHistory: ObservableObject {
    @Published private(set) var points = [ReceptionPoint]()
    private var server = ""
    private let queue = DispatchQueue(label: "Tunerfenster.ReceptionHistory", qos: .utility)
    private var lastNotice = [String: Date]()
    private var lastSave = Date.distantPast
    private var lastDiskCheck = Date.distantPast
    private var lastCompacted = Date.distantPast
    private var diskTask: Task<Void, Never>?
    private var free: Int64?

    static let retention: TimeInterval = 30 * 86400

    // Keep fine detail for one day, then a representative reading per tuner
    // and half hour. Preserve the worst sample and its transponder metadata.
    nonisolated static func compact(_ values: [ReceptionPoint], now: Date) -> [ReceptionPoint] {
        let recent = now.addingTimeInterval(-86400)
        let cutoff = now.addingTimeInterval(-30 * 86400)
        var buckets = [String: ReceptionPoint]()
        var detail = [ReceptionPoint]()
        for point in values where point.time >= cutoff {
            if point.time >= recent { detail.append(point); continue }
            let key = point.tuner + "/" + String(Int(point.time.timeIntervalSince1970 / 1800))
            if let other = buckets[key] {
                if other.problem && !point.problem { continue }
                if other.busy && !point.busy { continue }
            }
            buckets[key] = point
        }
        return buckets.values.sorted { $0.time < $1.time } + detail
    }
    private var file: URL? {
        guard UUID(uuidString: server) != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Tunerfenster/Reception/\(server).plist")
    }

    func configure(_ id: String) {
        guard server != id else { return }
        server = id
        diskTask?.cancel()
        free = nil
        lastDiskCheck = .distantPast
        lastSave = .distantPast
        lastCompacted = .distantPast
        points = []
        guard let file else { return }
        queue.async { [weak self] in
            guard let data = try? Data(contentsOf: file),
                  let saved = try? PropertyListDecoder().decode([ReceptionPoint].self, from: data) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.server == id else { return }
                let end = self.points.first?.time ?? Date()
                self.points.insert(contentsOf: saved.filter { $0.time < end && $0.time > Date().addingTimeInterval(-Self.retention) }, at: 0)
            }
        }
    }

    func sample(_ inputs: [Input], now: Date = Date(), multiplexes: [Multiplex] = [],
                subscriptions: [Subscription] = [], api: API? = nil) {
        guard !inputs.isEmpty, now.timeIntervalSince(points.last?.time ?? .distantPast) >= 30 else { return }
        if now.timeIntervalSince(lastCompacted) >= 1800 {
            lastCompacted = now
            points = Self.compact(points, now: now)
        }
        if let api, !api.connection.isRemote, now.timeIntervalSince(lastDiskCheck) >= 900 {
            lastDiskCheck = now
            diskTask = Task { [weak self] in
                let value = await api.freeRecordingBytes()
                if !Task.isCancelled { self?.free = value }
            }
        }
        let batch = inputs.map { input -> ReceptionPoint in
            let previous = points.last { $0.tuner == input.input }
            var point = ReceptionPoint(input, at: now, previous: previous)
            if let mux = Snapshot.multiplex(for: input, multiplexes: multiplexes) {
                point.frequency = mux.frequencyMHz
                point.mux = [mux.name, mux.polarisation, mux.orbital, mux.network].compactMap { $0 }.joined(separator: " · ")
            } else if point.busy { point.mux = input.stream }
            if point.mux != previous?.mux { point.continuityLoss = false }
            if point.busy {
                point.channels = Set(subscriptions.filter {
                    ($0.service ?? "").hasPrefix(input.input + "/")
                }.compactMap(\.channel)).sorted()
            }
            if input.id == inputs.first?.id { point.freeBytes = free }
            if point.outage, previous?.outage != true, UserDefaults.standard.bool(forKey: "receptionNotices"),
               now.timeIntervalSince(lastNotice[point.tuner] ?? .distantPast) >= 900,
               Bundle.main.bundleURL.pathExtension == "app" {
                lastNotice[point.tuner] = now
                let content = UNMutableNotificationContent()
                content.title = L10n.text("receptionOutage")
                content.body = L10n.text("receptionNoticeMessage", input.shortName)
                let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
            }
            return point
        }
        points.append(contentsOf: batch)
        if now.timeIntervalSince(lastSave) >= 300 { lastSave = now; save() }
    }

    func save(sync: Bool = false) {
        guard let file, !points.isEmpty else { return }
        let snapshot = points
        let write: @Sendable () -> Void = {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? PropertyListEncoder().encode(snapshot).write(to: file, options: .atomic)
        }
        if sync { queue.sync(execute: write) } else { queue.async(execute: write) }
    }

    func remove() {
        if let file { queue.async { try? FileManager.default.removeItem(at: file) } }
        configure("")
    }
}
