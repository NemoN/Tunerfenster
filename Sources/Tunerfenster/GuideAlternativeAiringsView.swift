import SwiftUI

struct GuideAlternativeAiringsView: View {
    let event: Programme
    let api: API
    let language: AppLanguage
    let clockFormat: ClockFormat
    let now: Date
    let refreshID: UUID
    let channelNames: [String: String]
    let recordingIndex: GuideRecordingIndex?
    let pending: Set<Int>
    let recordingOptions: (Programme) -> RecordingOptionsView.Request?
    let schedule: (Programme) async -> Programme?

    @State private var airings: [Programme]?
    @State private var loadError: AppError?
    @State private var retry = UUID()
    @State private var submitting = Set<Int>()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let loadError {
                Text(loadError.localizedDescription).font(.callout).foregroundStyle(ThemeColors.warning)
                Button(L10n.text("retryRecordings")) { retry = UUID() }
                    .buttonStyle(WorkspaceButtonStyle())
            } else if let airings {
                let upcoming = airings.filter { $0.startDate > now }
                if upcoming.isEmpty {
                    Text(L10n.text("guideNoAlternativeAirings")).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(upcoming) { airing in
                    if airing.id != upcoming.first?.id { Divider() }
                    row(for: airing)
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel(L10n.text("guideAlternativeAirings"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .task(id: [retry, refreshID]) {
            loadError = nil
            do {
                let results = try await api.alternativeAirings(for: event, language: language)
                try Task.checkCancellation()
                airings = results
            } catch {
                guard !Task.isCancelled else { return }
                loadError = .wrapping(error)
            }
        }
    }

    private func row(for airing: Programme) -> some View {
        let style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
            .hour().minute().locale(clockFormat.locale(language.locale))
        let date = airing.startDate.formatted(style)
        let channel = airing.channelName ?? channelNames[airing.channelUuid] ?? L10n.text("managementUnknownChannel")
        let status = GuideRecordingIndex.status(for: airing, index: recordingIndex)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(date).font(.callout.weight(.medium)).monospacedDigit()
                Text(channel).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .layoutPriority(1)
            Spacer(minLength: 0)
            if api.connection.isRemote {
                EmptyView()
            } else if status != nil || airing.hasRecording {
                let label = L10n.text(status == .recording ? "recordingInProgress" : "guideScheduled")
                ViewThatFits(in: .horizontal) {
                    Label(label, systemImage: "checkmark.circle").fixedSize()
                    Image(systemName: "checkmark.circle").accessibilityLabel(label)
                }
                .font(.caption).foregroundStyle(.secondary).help(label)
            } else {
                let label = L10n.text("guideRecordAiring", channel, date)
                Button {
                    guard submitting.insert(airing.id).inserted else { return }
                    Task {
                        defer { submitting.remove(airing.id) }
                        if let updated = await schedule(airing),
                           let index = airings?.firstIndex(where: { $0.id == updated.id }) {
                            airings?[index] = updated
                        }
                    }
                } label: { Label(L10n.text("guideRecord"), systemImage: "record.circle") }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(submitting.contains(airing.id) || pending.contains(airing.id))
                .accessibilityLabel(label).help(label)
                .accessibilityIdentifier("record-airing-\(airing.id)")
                RecordingOptionsButton(request: recordingOptions(airing)) {
                    Label(L10n.text("recordingOptionsAction"), systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help(L10n.text("recordingOptionsAction"))
            }
        }
    }
}
