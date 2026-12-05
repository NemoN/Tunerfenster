import SwiftUI

/// Fraction of a size interval used to interpolate between compact and regular geometry.
func layoutProgress(_ value: CGFloat, from lower: CGFloat, to upper: CGFloat) -> CGFloat {
    min(1, max(0, (value - lower) / (upper - lower)))
}

struct WorkspaceSearch: View {
    let title: String
    @Binding var text: String
    var showsShortcut = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.primary).accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(title).fixedSize()
                        Text(L10n.text("compactSearch")).fixedSize()
                    }
                    .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("", text: $text).textFieldStyle(.plain).focused($focused)
                    .accessibilityLabel(title)
            }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L10n.text("clearSearch"))
            } else if showsShortcut && !focused {
                Text(verbatim: "⌘F").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .font(.system(size: 14.5)).padding(.horizontal, 12).frame(height: 33)
        .background(Color(nsColor: WorkspacePalette.searchField), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: focused ? WorkspacePalette.blue : WorkspacePalette.controlBorder)) }
        .help(title)
        .background {
            Button(title) { focused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }
}

struct WorkspaceTab: View {
    let title: String
    var symbol: String? = nil
    let selected: Bool
    var fillsWidth = false
    var symbolFraction: CGFloat = 1
    var horizontalInset: CGFloat?
    var iconOnly = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * symbolFraction) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 16)).fixedSize()
                        .scaleEffect(symbolFraction).opacity(symbolFraction).frame(width: 18 * symbolFraction).accessibilityHidden(true)
                }
                if !iconOnly || symbol == nil { Text(title) }
            }
            .font(.system(size: 14, weight: selected ? .semibold : .medium)).lineLimit(1)
            .padding(.horizontal, horizontalInset ?? (symbol == nil ? 15 : 18)).frame(maxWidth: fillsWidth ? .infinity : nil).frame(height: 33)
            .foregroundStyle(selected ? Color(nsColor: WorkspacePalette.selectionText) : .primary)
            .background { if selected { WorkspaceSelectionBackground(fill: WorkspacePalette.tab) } }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel(title)
            .help(title)
    }
}

struct ChannelGroupFilters: View {
    let tags: [GuideTag]
    @Binding var group: String
    var maximumWidth: CGFloat = 208
    var compact = false

    var body: some View {
        WorkspaceMenu(title: tags.first(where: { $0.key == group })?.val ?? L10n.text("guideAllGroups"), symbol: "square.3.layers.3d") {
            Picker(L10n.text("guideGroup"), selection: $group) {
                Text(L10n.text("guideAllGroups")).tag("")
                ForEach(tags) { Text($0.val).tag($0.key) }
            }.pickerStyle(.inline)
        }.frame(minWidth: 95, idealWidth: 176, maxWidth: maximumWidth)
        let favorite = tags.first(where: \.isFavorites)
        Button {
            if let favorite { group = group == favorite.key ? "" : favorite.key }
        } label: {
            if compact { Image(systemName: group == favorite?.key ? "star.fill" : "star") }
            else { Label(L10n.text("favorites"), systemImage: group == favorite?.key ? "star.fill" : "star") }
        }
        .buttonStyle(WorkspaceButtonStyle(selected: group == favorite?.key))
        .accessibilityLabel(L10n.text("favorites")).help(L10n.text("favorites"))
        .accessibilityAddTraits(group == favorite?.key ? .isSelected : [])
        .disabled(favorite == nil)
    }
}

struct ProgrammeProgressLine: View {
    let event: Programme
    let date: Date
    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { proxy in
                let progress = event.progress(at: date)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(nsColor: WorkspacePalette.idle))
                    Capsule().fill(Color(nsColor: WorkspacePalette.blue)).frame(width: proxy.size.width * progress)
                }
            }.frame(height: 8)
                .accessibilityRepresentation {
                    ProgressView(value: event.progress(at: date))
                        .accessibilityLabel(L10n.text("programmeProgress"))
                }
            Text(L10n.text("minutesRemaining", String(max(0, Int(ceil((event.stop - date.timeIntervalSince1970) / 60))))))
                .font(.system(size: 12)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary)).monospacedDigit()
        }
    }
}

struct LiveIndicator: View {
    var onVideo = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let red = Color(nsColor: WorkspacePalette.programmeLive)
        HStack(spacing: 4) {
            Circle().fill(onVideo ? .white : red)
                .frame(width: onVideo ? 6 : 7, height: onVideo ? 6 : 7)
                .accessibilityHidden(true)
            Text("LIVE").font(.system(size: onVideo ? 11 : 13, weight: .bold))
                .foregroundStyle(onVideo || colorScheme == .dark ? .white : red)
        }
        .padding(.horizontal, onVideo ? 6 : 0)
        .frame(height: onVideo ? 20 : nil)
        .background {
            if onVideo {
                RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: WorkspacePalette.videoLiveBadge))
            }
        }
        .fixedSize()
    }
}

struct WorkspaceMenu<Content: View>: View {
    let title: String
    let symbol: String
    var iconOnly = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        Menu(content: content) {
            HStack(spacing: 8) {
                if iconOnly {
                    Image(systemName: symbol).accessibilityLabel(title)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Image(systemName: symbol).accessibilityHidden(true)
                            Text(title)
                        }.fixedSize()
                        Text(title).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true)
            }
            .font(.system(size: 14, weight: .medium)).padding(.horizontal, 13).frame(height: 33)
            .background(Color(nsColor: WorkspacePalette.control), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: WorkspacePalette.controlBorder)) }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .accessibilityLabel(title).help(title)
    }
}

struct WorkspaceButtonStyle: ButtonStyle {
    var prominent = false
    var selected = false
    var expands = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 12)
            .frame(minWidth: 35, maxWidth: expands ? .infinity : nil, minHeight: 33)
            .foregroundStyle(prominent ? Color.white : selected ? Color(nsColor: WorkspacePalette.selectionText) : .primary)
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(nsColor: prominent ? WorkspacePalette.primaryButton : selected ? WorkspacePalette.selection : WorkspacePalette.control))
                    .brightness(configuration.isPressed ? -0.09 : 0)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color(nsColor: prominent ? WorkspacePalette.primaryButton : selected ? WorkspacePalette.selectionBorder : WorkspacePalette.controlBorder))
            }
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? 1 : 0.5)
    }
}

struct WorkspaceSelectionBackground: View {
    let fill: NSColor
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        shape.fill(Color(nsColor: fill))
            .overlay {
                if scheme == .dark || contrast == .increased {
                    shape.inset(by: 1).strokeBorder(Color(nsColor: WorkspacePalette.selectionBorder))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct WorkspaceSegmentDivider: View {
    var body: some View {
        Rectangle().fill(Color(nsColor: WorkspacePalette.controlBorder)).frame(width: 1, height: 19)
            .accessibilityHidden(true)
    }
}

extension View {
    func workspaceSegments() -> some View {
        background(Color(nsColor: WorkspacePalette.chromeTop), in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: WorkspacePalette.panelBorder)).allowsHitTesting(false) }
    }
}
