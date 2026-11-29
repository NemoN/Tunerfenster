import SwiftUI

func recordingCountLabel(_ count: Int) -> String {
    L10n.text(count == 1 ? "recordingCountOne" : "recordingsCount", String(count))
}

struct RecordingFilters {
    var search = ""
    var channel = ""
    var unseen = false
    var active: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !channel.isEmpty || unseen }

    func results(in snapshot: RecordingListSnapshot, progress: (SavedRecording) -> RecordingProgress) -> [SavedRecording] {
        guard !channel.isEmpty || unseen else { return snapshot.filtered }
        return snapshot.filtered.filter { (channel.isEmpty || $0.channelname == channel) && (!unseen || !progress($0).seen) }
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
        HStack(spacing: compact ? 7 : 10) {
            WorkspaceSearch(title: L10n.text("searchRecordingLibrary"), text: $filters.search)
                .frame(minWidth: 130, maxWidth: 395)
            WorkspaceMenu(title: filters.channel.isEmpty ? L10n.text("guideAllChannels") : filters.channel, symbol: "tv") {
                Picker(L10n.text("guideChannel"), selection: $filters.channel) {
                    Text(L10n.text("guideAllChannels")).tag("")
                    ForEach(channels, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.inline)
            }.frame(minWidth: 145, idealWidth: 180, maxWidth: 200)
            Toggle(isOn: $filters.unseen) {
                if compact { Image(systemName: filters.unseen ? "checkmark.circle" : "circle") }
                else { Label(L10n.text("unseenFilter"), systemImage: "circle") }
            }
            .toggleStyle(.button).buttonStyle(WorkspaceButtonStyle(selected: filters.unseen))
            .accessibilityLabel(L10n.text("unseenFilter")).help(L10n.text("unseenFilter"))
            Spacer(minLength: 0)
            WorkspaceMenu(title: L10n.text("sortField" + sort.field.rawValue.capitalized), symbol: sort.ascending ? "arrow.up" : "arrow.down") {
                Picker(L10n.text("recordingSort"), selection: $sort) {
                    ForEach(RecordingSort.allCases, id: \.self) { Text(L10n.text($0.labelKey)).tag($0) }
                }.pickerStyle(.inline)
            }.fixedSize().help(L10n.text(sort.labelKey))
            Text(recordingCountLabel(count)).font(.system(size: 12)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).lineLimit(1)
            Menu {
                Button(L10n.text("refreshRecordings"), action: refresh)
            } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden)
                .fixedSize().accessibilityLabel(L10n.text("moreActions"))
        }.padding(.horizontal, 16).controlSize(.large)
        .onGeometryChange(for: Bool.self) { $0.size.width < 800 } action: { compact = $0 }
        .onChange(of: channels) { _, values in
            if !filters.channel.isEmpty && !values.contains(filters.channel) { filters.channel = "" }
        }
    }
}

struct RecordingRowTitle: View {
    let title: String
    let item: SavedRecording
    let date: String?
    let selected: Bool
    let progress: RecordingProgress
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: selected ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(selected ? Color(nsColor: WorkspacePalette.selectionText) : .primary)
            if selected {
                Text([item.channelname, date].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).lineLimit(1)
            }
            if progress.position > 0, !progress.seen, item.recordedDuration > 0 {
                ProgressView(value: min(1, Double(progress.position) / item.recordedDuration))
                    .controlSize(.mini).tint(Color(nsColor: WorkspacePalette.blue)).frame(maxWidth: 170)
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
                    WorkspaceSelectionBackground(fill: WorkspacePalette.selection)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                }
            })
    }
}
