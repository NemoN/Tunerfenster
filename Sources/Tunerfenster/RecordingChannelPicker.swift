import SwiftUI

struct RecordingChannelPicker: View {
    let channels: [Channel]
    @Binding var selection: String
    @Binding var showingChannels: Bool
    var unrestrictedTitle: String?
    var missingSelectionTitle: String?
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var selectedChannel: Channel? { channels.first { $0.uuid == selection } }
    private var selectionTitle: String {
        selectedChannel?.name ?? (selection.isEmpty ? unrestrictedTitle : missingSelectionTitle) ?? L10n.text("guideChannel")
    }

    private var matches: [Channel] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return channels }
        let locale = L10n.language.locale
        return channels.filter { GlobalSearch.matches($0, term: term, locale: locale) }
    }

    var body: some View {
        LabeledContent(L10n.text("guideChannel")) {
            Button {
                query = ""
                showingChannels.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text(selectionTitle).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: showingChannels ? "chevron.up" : "chevron.down").font(.caption)
                }
            }
            .accessibilityLabel(L10n.text("guideChannel"))
            .accessibilityValue(selectionTitle)
        }
        if showingChannels {
            LabeledContent {
                channelList
            } label: {
                EmptyView()
            }
        }
    }

    private var channelList: some View {
        let results = matches
        let showUnrestricted = unrestrictedTitle != nil && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("", text: $query, prompt: Text(L10n.text("tvChannelSearch")))
                    .textFieldStyle(.plain)
                    .accessibilityLabel(L10n.text("tvChannelSearch"))
                    .focused($searchFocused)
                    .onKeyPress(.return) {
                        if !showUnrestricted, results.count == 1, let channel = results.first { select(channel.uuid) }
                        return .handled
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.text("clearSearch"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if showUnrestricted, let unrestrictedTitle {
                        Button { select("") } label: { row(id: "", title: unrestrictedTitle) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection.isEmpty ? .isSelected : [])
                    }
                    ForEach(results, id: \.uuid) { channel in
                        Button { select(channel.uuid) } label: {
                            row(id: channel.uuid, title: channel.name,
                                number: GlobalSearch.channelNumber(channel, locale: L10n.language.locale))
                        }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(channel.uuid == selection ? .isSelected : [])
                    }
                }
            }
            .overlay {
                if results.isEmpty && !showUnrestricted {
                    Text(L10n.text("globalSearchNoResults")).foregroundStyle(.secondary)
                }
            }
            .frame(height: 135)
            .id(query)
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
        .task { searchFocused = true }
        .onExitCommand { showingChannels = false }
    }

    private func row(id: String, title: String, number: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .frame(width: 14)
                .opacity(id == selection ? 1 : 0)
                .accessibilityHidden(true)
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
            if let number {
                Text(number).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 7)
        .frame(minHeight: 27)
        .contentShape(Rectangle())
    }

    private func select(_ id: String) {
        selection = id
        showingChannels = false
    }
}
