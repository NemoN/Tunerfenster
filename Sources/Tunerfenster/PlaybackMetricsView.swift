import Charts
import SwiftUI
import UniformTypeIdentifiers

struct NetworkBufferSettings: View {
    @AppStorage("networkBufferMS") private var cache = 1000
    var body: some View {
        Picker(L10n.text("networkBuffer"), selection: $cache) {
            ForEach([250, 500, 1000, 2000, 3000, 5000, 10000], id: \.self) { Text("\($0) ms").tag($0) }
        }.fixedSize()
    }
}

struct PlaybackMetricsView: View {
    @ObservedObject var metrics: PlaybackMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let value = metrics.switchMS { Text(L10n.text("switchMS", String(value))) }
            if let last = metrics.recent.last {
                Text(L10n.text("processUsage", L10n.decimal(last.cpu), Int64(last.memory).formatted(.byteCount(style: .memory, spellsOutZero: false).locale(L10n.language.locale))))
                Chart(metrics.recent) { point in
                    LineMark(x: .value("UTC", point.date), y: .value("Δ", point.pictures))
                        .foregroundStyle(by: .value("Δ", L10n.text("statsVideoLost")))
                    LineMark(x: .value("UTC", point.date), y: .value("Δ", point.audio))
                        .foregroundStyle(by: .value("Δ", L10n.text("statsAudioLost")))
                }.frame(height: 88).environment(\.colorScheme, .dark)
            }
            HStack {
                if let deadline = metrics.deadline {
                    Button(L10n.text("stopMeasurement", L10n.time(deadline))) { metrics.finish() }
                } else {
                    Menu(L10n.text("runMeasurement")) {
                        ForEach([1, 2, 4, 8, 12, 24], id: \.self) { hours in
                            Button("\(hours) h") { metrics.begin(hours: hours) }
                        }
                    }.fixedSize()
                }
                if !metrics.test.isEmpty {
                    Button(L10n.text("historyExport")) {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.commaSeparatedText]
                        panel.nameFieldStringValue = "Tunerfenster-Playback.csv"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try metrics.csv.write(to: url, atomically: true, encoding: .utf8) }
                        catch { NSAlert(error: AppError.context("fileSaveFailed", .wrapping(error))).runModal() }
                    }
                }
            }.controlSize(.small).environment(\.colorScheme, .dark)
        }.font(.caption.monospacedDigit())
    }
}
