import Charts
import SwiftUI
import UniformTypeIdentifiers

struct TunerComparison: View {
    let samples: [ReceptionPoint]
    let others: [ReceptionPoint]

    var body: some View {
        let unit = samples.last { $0.snr != nil }?.snrUnit
        let values = (samples + others).filter { $0.busy && $0.snr != nil && $0.snrUnit == unit }
        VStack(alignment: .leading) {
            Text("SNR · \(unit ?? "–")").font(.caption.bold())
            Chart(values) { point in
                PointMark(x: .value("UTC", point.time), y: .value("SNR", point.snr ?? 0))
                    .symbolSize(7).foregroundStyle(by: .value(L10n.text("historyTuner"), point.tuner))
            }.frame(height: 130)
            if values.isEmpty { Text(L10n.text("historyWaiting")) }
        }
    }
}

struct ServerStatus: Decodable {
    let sw_version: String?
    let uptime: Double?
    let start_time: Double?
    func duration(at date: Date, oldest: Double?) -> String {
        let exact = uptime ?? start_time.map { date.timeIntervalSince1970 - $0 }
        guard let value = exact ?? oldest.map({ date.timeIntervalSince1970 - $0 }),
              value.isFinite, (0...1e10).contains(value) else { return "–" }
        let text = "\(Int(value / 86400)) d \(Int(value / 3600) % 24) h \(Int(value / 60) % 60) min"
        return exact != nil ? text : L10n.text("serverUpMinimum", text)
    }
}

struct TVClient: Identifiable, Decodable {
    let id: Int
    let peer: String?
    let type: String?
    let started: Double?
    let total_out: Double?
    var rate: Double? = nil
}

struct ReceptionIssue: Identifiable {
    let id: String
    let channels: [String]
    let count: Int

    static func summarize(_ samples: [ReceptionPoint]) -> [Self] {
        let groups = Dictionary(grouping: samples.filter(\.problem)) { item in
            [item.frequency.map { Multiplex.number($0) + " MHz" }, item.mux ?? item.tuner].compactMap { $0 }.joined(separator: " · ")
        }
        return groups.map { name, items in
            Self(id: name, channels: Set(items.flatMap { $0.channels ?? [] }).sorted(), count: items.count)
        }.sorted { $0.count > $1.count }
    }
}

struct ServerDiagnostics: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var history: ReceptionHistory
    @State private var status: ServerStatus?
    @State private var clients = [TVClient]()
    @State private var error: AppError?
    @State private var last = Date.distantPast
    @State private var issues = [ReceptionIssue]()
    @State private var disk = [ReceptionPoint]()

    private var duration: String {
        let oldest = (clients.compactMap(\.started) + monitor.subscriptions.compactMap(\.start)).filter { $0 > 0 }.min()
        return status?.duration(at: Date(), oldest: oldest) ?? "–"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("TVHeadend " + (status?.sw_version ?? "–")).font(.headline)
                    Spacer()
                    Text(L10n.text("serverUptime") + " · " + duration)
                    Button(L10n.text("diagnosisSave"), action: export)
                }
                Text(L10n.text("serverExportHint")).font(.caption).foregroundStyle(.secondary)
                if let error { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
                Divider()
                Text(L10n.text("serverClients")).font(.headline)
                ForEach(clients) { client in
                    row((client.type ?? "–") + " · " + (client.peer ?? "–"), rate: client.rate)
                }
                Text(L10n.text("serverStreams")).font(.headline)
                ForEach(monitor.subscriptions) { stream in
                    row([stream.client, stream.hostname, stream.channel ?? stream.title].compactMap { $0 }.joined(separator: " · "),
                        rate: stream.out ?? stream.in)
                }
                Divider()
                Text(L10n.text("serverStorage")).font(.headline)
                if let bytes = disk.last?.freeBytes {
                    Text(bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(L10n.language.locale)))
                    Chart(disk) { point in
                        LineMark(x: .value("UTC", point.time), y: .value("GB", Double(point.freeBytes ?? 0) / 1e9))
                    }.frame(height: 145)
                } else { Text(L10n.text("historyWaiting")) }
                Divider()
                Text(L10n.text("serverIssues")).font(.headline)
                if issues.isEmpty { Text(L10n.text("serverNoIssues")).foregroundStyle(.secondary) }
                ForEach(issues) { issue in
                    VStack(alignment: .leading) {
                        Text(issue.id + " · " + L10n.count(issue.count, one: "serverIssueCountOne", many: "serverIssueCount"))
                        if issue.channels.count > 1 {
                            Label(L10n.text("serverAffected"), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(ThemeColors.warning)
                        }
                        Text(issue.channels.joined(separator: ", ")).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: history.points.last?.time) {
            let values = history.points
            let summary = await Task.detached(priority: .utility) {
                (ReceptionIssue.summarize(values), values.filter { $0.freeBytes != nil })
            }.value
            guard !Task.isCancelled else { return }
            issues = summary.0
            disk = summary.1
        }
        .task(id: monitor.programmeAPI.map(ObjectIdentifier.init)) {
            clients = []
            status = nil
            error = nil
            guard let api = monitor.programmeAPI, !api.connection.isRemote else { return }
            let info: ServerStatus? = try? await api.read("serverinfo")
            guard !Task.isCancelled else { return }
            status = info
            while !Task.isCancelled {
                do {
                    let result: GridResponse<TVClient> = try await api.read("status/connections")
                    guard !Task.isCancelled else { return }
                    let now = Date()
                    let period = now.timeIntervalSince(last)
                    clients = result.entries.map { client in
                        var next = client
                        if let previous = clients.first(where: { $0.id == client.id && $0.started == client.started }),
                           let before = previous.total_out, let after = client.total_out, after >= before && period > 0 {
                            next.rate = (after - before) / period
                        }
                        return next
                    }
                    last = now
                    error = nil
                } catch { if !Task.isCancelled { self.error = .wrapping(error, retrying: true) } }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    private func row(_ name: String, rate: Double?) -> some View {
        HStack {
            Text(name).lineLimit(1)
            Spacer()
            Text(rate.map { L10n.decimal($0 / 125000) + " Mbit/s" } ?? "–").monospacedDigit()
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Tunerfenster.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let values = history.points
        let versions = [AppInfo.version, status?.sw_version ?? "–", duration]
        let speeds = clients.compactMap(\.rate)
        let streams = monitor.subscriptions.compactMap(\.out)
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    var indices = [String: Int]()
                    let rows = values.map { point -> [String: Any] in
                        if indices[point.tuner] == nil { indices[point.tuner] = indices.count + 1 }
                        var row: [String: Any] = ["time": point.time.ISO8601Format(), "input": indices[point.tuner] ?? 0,
                            "busy": point.busy, "outage": point.outage, "snrUnit": point.snrUnit, "signalUnit": point.signalUnit]
                        row["MHz"] = point.frequency
                        row["signal"] = point.signal
                        row["snr"] = point.snr
                        row["cc"] = point.cc
                        row["affected"] = point.channels?.count
                        row["Mbps"] = point.mbps
                        row["freeBytes"] = point.freeBytes
                        return row
                    }
                    let report: [String: Any] = ["app": versions[0], "tvheadend": versions[1], "uptime": versions[2],
                        "clientsBytesPerSecond": speeds, "streamsBytesPerSecond": streams, "samples": rows]
                    try JSONSerialization.data(withJSONObject: report).write(to: url, options: .atomic)
                }.value
            } catch { self.error = .context("fileSaveFailed", .wrapping(error)) }
        }
    }
}
