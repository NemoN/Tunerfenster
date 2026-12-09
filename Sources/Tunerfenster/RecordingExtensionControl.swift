import SwiftUI

struct RecordingExtensionControl: View {
    let api: API
    let uuid: String
    var event: Programme?
    let stop: TimeInterval?
    let didExtend: () -> Void
    @State private var sending = false
    @State private var confirmedEnd: Date?
    @State private var error: AppError?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                ForEach(RecordingExtension.allCases, id: \.self) { increment in
                    Button(L10n.text("extendRecordingMinutes", String(increment.rawValue))) {
                        Task { await extend(by: increment) }
                    }
                }
            } label: { Label(L10n.text("extendRecording"), systemImage: "clock.badge.plus") }
            .fixedSize()
            .disabled(sending)
            .accessibilityIdentifier("extendRecording")
            if let end = confirmedEnd ?? stop.flatMap({ $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }) {
                Text(L10n.text("extendRecordingEnd", L10n.time(end, seconds: false)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error.localizedDescription).font(.caption).foregroundStyle(ThemeColors.warning) }
        }
        .onChange(of: stop) { _, _ in confirmedEnd = nil }
    }

    @MainActor private func extend(by increment: RecordingExtension) async {
        guard !sending else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            confirmedEnd = try await api.extendRecording(uuid: uuid, by: increment, event: event)
            didExtend()
        } catch { self.error = .context("extendRecordingFailed", .wrapping(error)) }
    }
}
