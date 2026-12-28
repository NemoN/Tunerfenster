import Charts
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct ReceptionSettingsPanel: View {
    @AppStorage("receptionNotices") private var notices = false
    @Environment(\.openWindow) private var open
    @State private var denied = false
    var body: some View {
        Button(L10n.text("receptionHistory")) { open(id: "receptionHistory") }
        Toggle(L10n.text("receptionNotices"), isOn: Binding(get: { notices }, set: { value in
            if !value { notices = false; return }
            Task {
                notices = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
                denied = !notices
            }
        }))
        if denied { Text(L10n.text("recordingNoticeDenied")).foregroundStyle(ThemeColors.warning) }
    }
}

struct ReceptionHistoryView: View {
    @ObservedObject var fleet: ServerFleet
    @State private var server = ""
    var body: some View {
        let node = fleet.nodes.first { $0.id == server } ?? fleet.activeNode
        VStack(alignment: .leading, spacing: 0) {
            Picker(L10n.text("settingsServer"), selection: $server) {
                ForEach(fleet.nodes) { Text($0.profile.label).tag($0.id) }
            }
            .onAppear { server = node.id }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(WorkspacePalette.chrome)
            Divider()
            TabView {
                HistoryCharts(history: node.monitor.history).padding().tabItem { Text(L10n.text("receptionHistory")) }
                ServerDiagnostics(monitor: node.monitor, history: node.monitor.history)
                    .padding().tabItem { Text(L10n.text("serverDiagnostics")) }
            }.id(node.id).padding(12)
        }
        .frame(minWidth: 650, minHeight: 490)
        .background(Color(nsColor: WorkspacePalette.canvas))
    }
}

private struct HistoryCharts: View {
    @ObservedObject var history: ReceptionHistory
    @State private var tuner = ""
    @State private var hours = 24
    @State private var compare = ""
    @State private var failure: AppError?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            let start = tick.date.addingTimeInterval(-Double(hours) * 3600)
            let all = history.points.filter { $0.time >= start }
            let names = Set(all.map(\.tuner)).sorted()
            let chosen = names.contains(tuner) ? tuner : names.first ?? ""
            let samples = all.filter { $0.tuner == chosen }
            let server = Dictionary(grouping: all, by: \.time).map { time, inputs in
                let rates = inputs.compactMap(\.mbps)
                return Reading(time, rates.isEmpty ? nil : rates.reduce(0, +))
            }.sorted { $0.time < $1.time }
            ScrollView { VStack(alignment: .leading, spacing: 12) {
                GuideFilterLayout {
                    Picker(L10n.text("historyTuner"), selection: $tuner) {
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }.onChange(of: chosen, initial: true) { _, value in tuner = value }
                    Picker(L10n.text("historyCompare"), selection: $compare) {
                        Text("–").tag("")
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("", selection: $hours) {
                        ForEach([1, 6, 24, 168, 720], id: \.self) {
                            Text($0 <= 24 ? "\($0) h" : "\($0 / 24) d").tag($0)
                        }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Button(L10n.text("historyExport")) { export(all) }
                        .buttonStyle(WorkspaceButtonStyle(compact: true)).fixedSize().disabled(all.isEmpty)
                }
                if let failure { Text(failure.localizedDescription).foregroundStyle(ThemeColors.warning) }
                if !compare.isEmpty && compare != chosen {
                    TunerComparison(samples: samples, others: all.filter { $0.tuner == compare })
                }
                if samples.isEmpty { Text(L10n.text("historyWaiting")).foregroundStyle(.secondary) }
                else {
                    let problems = samples.indices.filter { samples[$0].outage && ($0 == 0 || !samples[$0 - 1].outage) }.count
                    Text(L10n.text("historySummary", String(problems), String(samples.filter(\.busy).count * 100 / samples.count)))
                    let signal = samples.last(where: { $0.signal != nil })?.signalUnit ?? ""
                    let snr = samples.last(where: { $0.snr != nil })?.snrUnit ?? ""
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 12) {
                        graph("Signal \(signal)", samples.map { Reading($0.time, $0.busy && $0.signalUnit == signal ? $0.signal : nil) })
                        graph("SNR \(snr)", samples.map { Reading($0.time, $0.busy && $0.snrUnit == snr ? $0.snr : nil) })
                        graph(L10n.text("historyTuner") + " · Mbit/s", samples.map { Reading($0.time, $0.mbps) })
                        graph(L10n.text("settingsServer") + " · Mbit/s", server)
                        graph(L10n.text("continuityErrors"), samples.map { Reading($0.time, $0.cc.map { Double($0) }) })
                        graph(L10n.text("historyBusy"), samples.map { Reading($0.time, $0.busy ? 1 : 0) })
                    }
                }
                Spacer(minLength: 0)
                Text(L10n.text("historyHint")).font(.caption).foregroundStyle(.secondary)
            } }
        }
    }

    private struct Reading: Identifiable {
        let time: Date
        let value: Double?
        var id: Date { time }
        init(_ time: Date, _ value: Double?) { self.time = time; self.value = value }
    }

    private func graph(_ title: String, _ points: [Reading]) -> some View {
        let valid = points.filter { $0.value != nil }
        return VStack(alignment: .leading) {
            Text(title).font(.caption.bold())
            Chart(sparseReadings(valid)) { point in
                PointMark(x: .value(L10n.text("historyTime"), point.time), y: .value(title, point.value ?? 0))
                    .symbolSize(valid.count > 240 ? 5 : 12)
            }
            .overlay { if valid.isEmpty { Text("–") } }
            .frame(minHeight: 86, idealHeight: 120)
        }.padding(8).recordingPanel()
    }

    private func sparseReadings(_ values: [Reading]) -> [Reading] {
        guard values.count > 900 else { return values }
        return stride(from: 0, to: values.count, by: 1 + values.count / 900).map { values[$0] }
    }

    private func export(_ points: [ReceptionPoint]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Tunerfenster.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = "UTC,Tuner,Busy,Signal,SignalUnit,SNR,SNRUnit,Mbit/s,CC,Outage\n" + points.map(\.csv).joined(separator: "\n")
        do { try csv.write(to: url, atomically: true, encoding: .utf8); failure = nil }
        catch { failure = .context("fileSaveFailed", .wrapping(error)) }
    }
}
