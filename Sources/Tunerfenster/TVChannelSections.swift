import SwiftUI

/// Keep every playable row in exactly one section. Searches retain the normal channel order.
struct TVChannelSections<Row: View>: View {
    let rows: [TVChannelRow]
    let history: [String]
    var frequent = [String]()
    var compact = false
    @State private var showsFrequent = false
    @ViewBuilder let row: (TVChannelRow) -> Row

    var body: some View {
        let hasFrequent = !frequent.isEmpty && rows.contains { frequent.contains($0.id) }
        let hasRecent = !history.isEmpty && rows.contains { history.contains($0.id) }
        let useFrequent = hasFrequent && (showsFrequent || !hasRecent)
        let sections = TVChannelRow.partition(rows, history: useFrequent ? frequent : history)
        if sections.recent.isEmpty {
            ForEach(rows, content: row)
        } else {
            Section {
                ForEach(sections.recent, content: row)
            } header: {
                let key = useFrequent ? "frequentChannels" : "recentChannels"
                let icon = useFrequent ? "chart.bar" : "clock"
                if hasFrequent && hasRecent {
                    Menu {
                        Picker(L10n.text("channelHistoryOrder"), selection: $showsFrequent) {
                            Text(L10n.text("recentChannels")).tag(false)
                            Text(L10n.text("frequentChannels")).tag(true)
                        }.pickerStyle(.inline)
                    } label: { heading(key, icon: icon) }
                    .menuStyle(.borderlessButton).fixedSize().help(L10n.text("channelHistoryOrder"))
                } else {
                    heading(key, icon: icon)
                }
            }
            if !sections.others.isEmpty {
                Section {
                    ForEach(sections.others, content: row)
                } header: { heading("otherChannels", icon: "list.bullet") }
            }
        }
    }

    private func heading(_ key: String, icon: String) -> some View {
        Group {
            if compact {
                Image(systemName: icon).accessibilityLabel(L10n.text(key)).help(L10n.text(key))
            } else {
                Text(L10n.text(key))
            }
        }
        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
        .padding(.vertical, 3)
    }

}

extension TVChannelRow {
    static func partition(_ rows: [Self], history: [String]) -> (recent: [Self], others: [Self]) {
        guard !history.isEmpty else { return ([], rows) }
        let ids = Set(history)
        let available = Dictionary(rows.filter { ids.contains($0.id) }.map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        return (history.compactMap { available[$0] }, rows.filter { !ids.contains($0.id) })
    }
}
