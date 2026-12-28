import SwiftUI

struct RecordingLibraryHeader: View {
    @Binding var grouping: RecordingGrouping
    let loading: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                WorkspaceSegmentedPicker(title: L10n.text("libraryGrouping"), values: [.folders, .series],
                                         selection: $grouping, symbol: { $0 == .folders ? "folder" : "rectangle.stack" }) {
                    L10n.text($0 == .folders ? "libraryFolders" : "librarySeries")
                }
                .frame(maxWidth: .infinity)
                if loading { ProgressView().controlSize(.small) }
            }
            Divider()
        }
        .padding(.horizontal, RecordingWorkspaceLayout.panelInset)
        .padding(.top, RecordingWorkspaceLayout.panelInset)
    }
}

struct RecordingGroupLabel: View {
    @Environment(\.workspaceAccent) private var accent
    let title: String
    let symbol: String
    let count: String
    let countDescription: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Color(nsColor: accent.workspace.link))
                .frame(width: 17)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            Text(count).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .lineLimit(1)
        .frame(minHeight: 28)
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([countDescription, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

struct RecordingSeriesRows<Row: View>: View {
    let index: RecordingSeriesIndex
    let groups: [RecordingSeriesIndex.Group]
    let selectedID: String?
    let progress: (SavedRecording) -> RecordingProgress
    @Binding var expanded: Set<RecordingSeriesIndex.Key>
    let source: RecordingServerSource?
    let monitor: Monitor?
    let play: (SavedRecording) -> Void
    @State private var overview: RecordingSeriesIndex.Group?
    @ViewBuilder let row: (SavedRecording) -> Row

    var body: some View {
        ForEach(groups) { group in
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(group.id) }, set: { open in
                if open { expanded.insert(group.id) } else { expanded.remove(group.id) }
            })) {
                ForEach(group.episodes, content: row)
            } label: {
                let count = group.episodes.count
                let caption = L10n.text(count == 1 ? "libraryEpisodeCountOne" : "libraryEpisodeCount", String(count))
                let unseen = group.episodes.filter { !progress($0).seen }.count
                HStack(spacing: 8) {
                    RecordingGroupLabel(title: group.title, symbol: "rectangle.stack", count: caption, countDescription: caption,
                                        detail: unseen > 0 ? L10n.text("libraryUnseenCount", String(unseen)) : nil)
                    Button { overview = index.group(for: group.id) } label: { Image(systemName: "info.circle") }
                        .buttonStyle(.borderless)
                        .help(L10n.text("seriesOverview"))
                        .accessibilityLabel(L10n.text("seriesOverview") + " · " + group.title)
                }
            }
        }
        .sheet(item: $overview) { group in
            SeriesOverviewView(title: group.title, episodes: group.episodes, source: source, monitor: monitor,
                               progress: progress, play: play)
        }
        .onChange(of: index.key(for: selectedID), initial: true) { _, key in
            if let key { expanded.insert(key) }
        }
    }
}
