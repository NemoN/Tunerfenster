import SwiftUI

enum TVChannelOrder: String, Codable, CaseIterable {
    case recent, frequent, number, name

    var titleKey: String {
        switch self {
        case .recent: "recentChannels"
        case .frequent: "frequentChannels"
        case .number: "channelOrderNumber"
        case .name: "channelOrderName"
        }
    }

    var symbol: String {
        switch self {
        case .recent: "clock"
        case .frequent: "chart.bar"
        case .number: "list.number"
        case .name: "textformat.abc"
        }
    }

    /// Sort after applying the local channel library, without rewriting its manual order.
    func sorted(_ rows: [TVChannelRow]) -> [TVChannelRow] {
        switch self {
        case .recent, .frequent: rows
        case .number: rows.sorted(by: TVChannelRow.byNumber)
        case .name: rows.sorted(by: TVChannelRow.byName)
        }
    }

    func sections(_ rows: [TVChannelRow], history: [String], frequent: [String], searching: Bool)
        -> (first: [TVChannelRow], others: [TVChannelRow], heading: TVChannelOrder?) {
        guard self == .recent || self == .frequent else { return (rows, [], self) }
        guard !searching else { return (rows, [], nil) }
        let groups = TVChannelRow.partition(rows, history: self == .recent ? history : frequent)
        return groups.recent.isEmpty ? (rows, [], nil) : (groups.recent, groups.others, self)
    }
}

struct TVChannelOrderMenu<Label: View>: View {
    @ObservedObject var monitor: Monitor
    @ViewBuilder let label: () -> Label

    var body: some View {
        let title = L10n.text("channelListOrder")
        Menu {
            Picker(title, selection: Binding(get: { monitor.tvChannelOrder }, set: monitor.setTVChannelOrder)) {
                ForEach(TVChannelOrder.allCases, id: \.self) { option in
                    Text(L10n.text(option.titleKey)).tag(option)
                }
            }.pickerStyle(.inline)
        } label: { label() }
        .menuStyle(.borderlessButton)
        .accessibilityLabel(title).accessibilityValue(L10n.text(monitor.tvChannelOrder.titleKey))
        .help(title)
    }
}

struct TVChannelSections<Row: View>: View {
    @ObservedObject var monitor: Monitor
    let rows: [TVChannelRow]
    let searching: Bool
    var compact = false
    var showsOrderMenu = true
    @ViewBuilder let row: (TVChannelRow) -> Row

    var body: some View {
        let order = monitor.tvChannelOrder
        let sections = order.sections(rows, history: monitor.watchedChannels,
                                      frequent: monitor.frequentChannels, searching: searching)
        if !sections.first.isEmpty {
            let firstRows = ForEach(sections.first, content: row)
            if showsOrderMenu {
                Section {
                    firstRows
                } header: {
                    TVChannelOrderMenu(monitor: monitor) {
                        heading(sections.heading?.titleKey ?? "channelListOrder", icon: sections.heading?.symbol ?? "arrow.up.arrow.down")
                    }.fixedSize()
                }
            } else {
                firstRows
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
                HStack(spacing: 6) {
                    if key == "otherChannels" { Color(nsColor: .separatorColor).frame(width: 22, height: 0.5) }
                    Image(systemName: icon).accessibilityLabel(L10n.text(key)).help(L10n.text(key))
                    if key == "otherChannels" { Color(nsColor: .separatorColor).frame(width: 22, height: 0.5) }
                }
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
