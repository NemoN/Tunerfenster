import SwiftUI

/// Fraction of a size interval used to interpolate between compact and regular geometry.
func layoutProgress(_ value: CGFloat, from lower: CGFloat, to upper: CGFloat) -> CGFloat {
    min(1, max(0, (value - lower) / (upper - lower)))
}

struct WorkspaceHeaderRow<Content: View>: View {
    var spacing: CGFloat = 10
    var tight = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: spacing, content: content)
                .frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
                .padding(.horizontal, tight ? 10 : 16)
                .padding(.vertical, 8)
                .controlSize(.large)
                .buttonStyle(WorkspaceButtonStyle(tight: tight))
            Divider()
        }
    }
}

private struct WorkspaceSearchAction: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var focusWorkspaceSearch: (() -> Void)? {
        get { self[WorkspaceSearchAction.self] }
        set { self[WorkspaceSearchAction.self] = newValue }
    }
}

struct WorkspaceSearchCommand: View {
    @FocusedValue(\.focusWorkspaceSearch) private var focusSearch

    var body: some View {
        Button(L10n.text("findInWorkspace")) { focusSearch?() }
            .keyboardShortcut("f")
            .disabled(focusSearch == nil)
    }
}

struct WorkspaceSearch: View {
    @Environment(\.workspaceAccent) private var accent
    let title: String
    @Binding var text: String
    var focusRequest: UUID? = nil
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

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
                    .accessibilityIdentifier("workspaceSearch")
            }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L10n.text("clearSearch"))
            } else if enabled && !focused {
                Text(verbatim: "⌘F").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .font(.system(size: 14.5)).padding(.horizontal, 12).frame(height: 33)
        .frame(minWidth: 128, idealWidth: 350, maxWidth: 350)
        .background(Color(nsColor: WorkspacePalette.searchField), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: focused ? accent.workspace.link : WorkspacePalette.controlBorder)) }
        .contentShape(Rectangle())
        .onTapGesture { if enabled { focused = true } }
        .help(title)
        .opacity(enabled ? 1 : 0.6)
        .focusedSceneValue(\.focusWorkspaceSearch, enabled ? { focused = true } : nil)
        .onChange(of: focusRequest) { _, _ in if enabled { focused = true } }
    }
}

struct WorkspaceRefreshButton: View {
    @AppStorage("customShortcuts") private var shortcuts = Data()
    var title = L10n.text("refresh")
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "arrow.clockwise") }
            .help(AppShortcut.refresh.help(title, shortcuts: shortcuts)).accessibilityLabel(title)
    }
}

struct WorkspaceCount: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            .lineLimit(1).fixedSize()
    }
}

struct WorkspaceTab: View {
    @Environment(\.workspaceAccent) private var accent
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
            .foregroundStyle(selected ? Color(nsColor: accent.workspace.text) : .primary)
            .background { if selected { WorkspaceSelectionBackground(isTab: true) } }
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
    var groupIconOnly = false

    var body: some View {
        WorkspaceMenu(title: tags.first(where: { $0.key == group })?.displayName ?? L10n.text("guideAllGroups"),
                      symbol: "square.3.layers.3d", iconOnly: groupIconOnly) {
            Picker(L10n.text("guideGroup"), selection: $group) {
                Text(L10n.text("guideAllGroups")).tag("")
                ForEach(tags) { Text($0.displayName).tag($0.key) }
            }.pickerStyle(.inline)
        }.frame(minWidth: groupIconOnly ? nil : 95, idealWidth: groupIconOnly ? nil : 176,
                maxWidth: groupIconOnly ? nil : maximumWidth)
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
    @Environment(\.workspaceAccent) private var accent
    let event: Programme
    let date: Date
    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { proxy in
                let progress = event.progress(at: date)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(nsColor: WorkspacePalette.idle))
                    Capsule().fill(Color(nsColor: accent.workspace.link)).frame(width: proxy.size.width * progress)
                }
            }.frame(height: 8)
                .accessibilityRepresentation {
                    ProgressView(value: event.progress(at: date))
                        .accessibilityLabel(L10n.text("programmeProgress"))
                }
            Text(L10n.text("minutesRemaining", String(event.remainingMinutes(at: date))))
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
            Circle().fill(onVideo ? .white : ThemeColors.recording)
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
            .font(.system(size: 14, weight: .medium)).padding(.horizontal, iconOnly ? 9 : 13).frame(height: 33)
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
    var compact = false
    var tight = false
    var labelColor: Color?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.workspaceAccent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        let colors = accent.workspace
        let fill = prominent ? colors.button : selected ? colors.selection : WorkspacePalette.control
        let border = prominent ? colors.button : selected ? colors.outline : WorkspacePalette.controlBorder
        let text = prominent ? Color.white : selected ? Color(nsColor: colors.text) : Color.primary
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label
            .font(.system(size: compact ? 12 : 14, weight: .medium))
            .padding(.horizontal, compact || tight ? 8 : 12)
            .frame(minWidth: compact ? 26 : 35, maxWidth: expands ? .infinity : nil, minHeight: compact ? 26 : 33)
            .foregroundStyle(labelColor ?? text)
            .background {
                shape.fill(Color(nsColor: fill))
                    .overlay { if configuration.isPressed { shape.fill(.black.opacity(0.08)) } }
            }
            .overlay { shape.strokeBorder(Color(nsColor: border)) }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.5)
    }
}

struct WorkspaceSelectionBackground: View {
    @Environment(\.workspaceAccent) private var accent
    var isTab = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        shape.fill(Color(nsColor: isTab ? accent.workspace.tab : accent.workspace.selection))
            .overlay {
                if scheme == .dark || contrast == .increased {
                    shape.inset(by: 1).strokeBorder(Color(nsColor: accent.workspace.outline))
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
