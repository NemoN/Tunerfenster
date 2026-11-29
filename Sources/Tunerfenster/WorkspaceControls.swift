import SwiftUI

struct WorkspaceSearch: View {
    let title: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(title, text: $text).textFieldStyle(.plain).focused($focused)
                .accessibilityLabel(title)
            if !text.isEmpty {
                Button { text = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L10n.text("clearSearch"))
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Color.accentColor : Color.primary.opacity(0.18)) }
        .background {
            Button(title) { focused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }
}

struct WorkspaceTab: View {
    let title: String
    var symbol: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium)).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 31)
            .foregroundStyle(selected ? Color.accentColor : .primary)
            .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ChannelGroupFilters: View {
    let tags: [GuideTag]
    @Binding var group: String

    var body: some View {
        WorkspaceMenu(title: tags.first(where: { $0.key == group })?.val ?? L10n.text("guideAllGroups"), symbol: "square.3.layers.3d") {
            Picker(L10n.text("guideGroup"), selection: $group) {
                Text(L10n.text("guideAllGroups")).tag("")
                ForEach(tags) { Text($0.val).tag($0.key) }
            }.pickerStyle(.inline)
        }.frame(minWidth: 95, idealWidth: 176, maxWidth: 205)
        let favorite = tags.first(where: \.isFavorites)
        Button {
            if let favorite { group = group == favorite.key ? "" : favorite.key }
        } label: {
            Label(L10n.text("favorites"), systemImage: group == favorite?.key ? "star.fill" : "star")
        }
        .foregroundStyle(group == favorite?.key ? Color.accentColor : .primary)
        .accessibilityAddTraits(group == favorite?.key ? .isSelected : [])
        .disabled(favorite == nil)
    }
}

struct ProgrammeProgressLine: View {
    let event: Programme
    let date: Date
    var body: some View {
        HStack(spacing: 12) {
            ProgressView(value: event.progress(at: date)).accessibilityLabel(L10n.text("programmeProgress"))
            Text(L10n.text("minutesRemaining", String(max(0, Int(ceil((event.stop - date.timeIntervalSince1970) / 60))))))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

struct LiveIndicator: View {
    var onVideo = false
    var body: some View {
        HStack(spacing: 4) {
            Circle().frame(width: 7, height: 7)
            Text("LIVE").font(.caption.weight(.bold))
        }
        .foregroundStyle(onVideo ? Color.white : Color.red)
        .padding(.horizontal, onVideo ? 6 : 0).padding(.vertical, onVideo ? 3 : 0)
        .background(onVideo ? Color.red : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct WorkspaceMenu<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        Menu(content: content) {
            HStack(spacing: 8) {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).frame(height: 31)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.18)) }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
