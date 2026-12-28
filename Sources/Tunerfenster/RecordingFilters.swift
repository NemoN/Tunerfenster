import SwiftUI

func recordingCountLabel(_ count: Int) -> String {
    L10n.text(count == 1 ? "recordingCountOne" : "recordingsCount", String(count))
}

enum RecordingWatchFilter: String, CaseIterable {
    case all, unseen, started, seen
    var title: String {
        switch self {
        case .all: L10n.text("all")
        case .unseen: L10n.text("unseenFilter")
        case .seen: L10n.text("seenFilter")
        case .started: L10n.text("libraryContinueWatching")
        }
    }
}

struct RecordingFilters {
    var search = ""
    var channel = ""
    var watch = RecordingWatchFilter.all
    var onMac = false
    var active: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !channel.isEmpty || watch != .all || onMac }

    var menuTitle: String {
        let labels = [watch == .all ? nil : watch.title, onMac ? L10n.text("libraryOnMac") : nil].compactMap { $0 }
        return labels.isEmpty ? L10n.text("libraryFilter") : labels.joined(separator: " · ")
    }

    func results(in snapshot: RecordingListSnapshot, local: (SavedRecording) -> Bool,
                 progress: (SavedRecording) -> RecordingProgress) -> [SavedRecording] {
        guard !channel.isEmpty || watch != .all || onMac else { return snapshot.filtered }
        return snapshot.filtered.filter { item in
            guard (channel.isEmpty || item.channelname == channel) && (!onMac || local(item)) else { return false }
            switch watch {
            case .all: return true
            case .seen: return progress(item).seen
            case .unseen: return !progress(item).seen
            case .started: return progress(item).canResume && (item.canPlay || local(item))
            }
        }
    }
}

struct RecordingFilterBar: View {
    @State private var compact = false
    @Binding var filters: RecordingFilters
    @Binding var sort: RecordingSort
    let channels: [String]
    let count: Int
    let refresh: () -> Void

    var body: some View {
        WorkspaceHeaderRow(spacing: compact ? 7 : 10) {
            WorkspaceSearch(title: L10n.text("searchRecordingLibrary"), text: $filters.search)
            WorkspaceMenu(title: filters.channel.isEmpty ? L10n.text("guideAllChannels") : filters.channel, symbol: "tv") {
                Picker(L10n.text("guideChannel"), selection: $filters.channel) {
                    Text(L10n.text("guideAllChannels")).tag("")
                    ForEach(channels, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.inline)
            }.frame(minWidth: 145, idealWidth: 180, maxWidth: 200)
            WorkspaceMenu(title: filters.menuTitle, symbol: filters.onMac || filters.watch != .all
                          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle", iconOnly: compact) {
                Picker(L10n.text("libraryWatchStatus"), selection: $filters.watch) {
                    ForEach(RecordingWatchFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.inline)
                Divider()
                Toggle(L10n.text("libraryOnMac"), isOn: $filters.onMac)
            }.frame(maxWidth: compact ? 58 : 220)
            Spacer(minLength: 0)
            WorkspaceMenu(title: L10n.text("sortField" + sort.field.rawValue.capitalized),
                          symbol: sort.ascending ? "arrow.up" : "arrow.down", iconOnly: compact) {
                Picker(L10n.text("recordingSort"), selection: $sort) {
                    ForEach(RecordingSort.allCases, id: \.self) { Text(L10n.text($0.labelKey)).tag($0) }
                }.pickerStyle(.inline)
            }.fixedSize().help(L10n.text(sort.labelKey))
            WorkspaceCount(title: recordingCountLabel(count))
            WorkspaceRefreshButton(title: L10n.text("refreshRecordings"), action: refresh)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 800 } action: { compact = $0 }
        .onChange(of: channels) { _, values in
            if !filters.channel.isEmpty && !values.contains(filters.channel) { filters.channel = "" }
        }
    }
}

struct RecordingRowTitle: View {
    @Environment(\.workspaceAccent) private var accent
    let title: String
    let item: SavedRecording
    let date: String?
    let selected: Bool
    let progress: RecordingProgress
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: selected ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(selected ? Color(nsColor: accent.workspace.text) : .primary)
            if selected {
                Text([item.channelname, date].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).lineLimit(1)
            }
            if progress.position > 0, !progress.seen, item.recordedDuration > 0 {
                ProgressView(value: min(1, Double(progress.position) / item.recordedDuration))
                    .controlSize(.mini).tint(Color(nsColor: accent.workspace.link)).frame(maxWidth: 170)
            }
        }
    }
}

extension View {
    func recordingSelection(_ selected: Bool) -> some View {
        padding(.horizontal, 7)
            .listRowBackground(ZStack {
                Color(nsColor: WorkspacePalette.panel)
                if selected {
                    WorkspaceSelectionBackground()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                }
            })
    }
}
