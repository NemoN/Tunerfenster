import SwiftUI

struct GuideLibraryView: View {
    let event: Programme
    let api: API
    let library: RecordingLibrary
    let refreshID: UUID
    @Environment(\.playGuideRecording) private var play
    @State private var catalogue: GuideLibrary?
    @State private var matches = [GuideLibrary.Match]()
    @State private var limit = 3
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let first = matches.first {
                Divider()
                HStack {
                    Text(L10n.text("guideAlreadyRecorded")).font(.callout.weight(.semibold))
                    Spacer()
                    Text(String(matches.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if first.possibleDuplicate {
                    Label(L10n.text("guidePossibleDuplicate"), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(ThemeColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("guidePossibleDuplicate")
                }
                ForEach(matches.prefix(limit)) { match in
                    recordingButton(match)
                }
                if matches.count > 3 {
                    Button(L10n.text(limit < matches.count ? "guideMoreRecordings" : "guideFewerRecordings")) {
                        limit = limit < matches.count ? limit + 10 : 3
                    }.buttonStyle(.link).font(.callout)
                }
                if unavailable {
                    Text(L10n.text("recordingFileUnavailable")).font(.callout).foregroundStyle(ThemeColors.warning)
                }
                Divider()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: refreshID) {
            let scope = SelectionStore.scope(for: api.connection)
            let downloads = OfflineRecordings.shared.localRecordings(scope: scope).compactMap { item, url in url == nil ? nil : item }
            do {
                let snapshot = try await GuideLibrary.load(api: api, downloads: downloads)
                try Task.checkCancellation()
                catalogue = snapshot
            } catch {
                guard !Task.isCancelled, catalogue == nil else { return }
                // A user without DVR access can still play their own downloads.
                catalogue = GuideLibrary(recordings: [], downloads: downloads)
            }
        }
        .onChange(of: event, initial: true) { _, _ in
            limit = 3
            unavailable = false
            matches = catalogue?.matches(event) ?? []
        }
        .onChange(of: catalogue?.revision) { _, _ in
            matches = catalogue?.matches(event) ?? []
        }
    }

    private func recordingButton(_ match: GuideLibrary.Match) -> some View {
        let item = match.item
        let progress = library.progress(for: item)
        let local = item.offlineRecordingID != nil
        let unknown = local && item.playcount == nil && item.watched == nil && item.playposition == nil
        let status = unknown ? L10n.text("recordingProgressUnknown") : progress.label
        let detail = [item.compactDateLabel, progress.canResume ? progress.playLabel : nil,
                      local ? L10n.text("offlineAvailable") : nil].compactMap { $0 }.joined(separator: " · ")
        return Button {
            unavailable = !play(item, api)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: unknown ? "questionmark.circle" : progress.symbol)
                    .foregroundStyle(.secondary).frame(width: 15)
                VStack(alignment: .leading, spacing: 2) {
                    Text(match.title).font(.callout.weight(.medium)).lineLimit(2)
                    if !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").font(.caption).foregroundStyle(Color.accentColor)
            }
            .padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([item.name, status, item.dateLabel].compactMap { $0 }.joined(separator: " · "))
        .accessibilityLabel(L10n.text("playRecording", match.title))
        .accessibilityValue(status)
        .accessibilityIdentifier("guidePlayRecording")
    }
}
