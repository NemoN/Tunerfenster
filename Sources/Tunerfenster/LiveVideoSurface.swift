import SwiftUI

struct LiveVideoSurface: View {
    @ObservedObject var playback: Playback
    var focused = true
    let onDoubleClick: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if focused, let navigation = playback.teletext {
                TeletextControls(playback: playback, navigation: navigation)
            }
            VideoSurface(playback: playback, onDoubleClick: onDoubleClick)
                .id(ObjectIdentifier(playback))
        }
    }
}

private struct TeletextControls: View {
    let playback: Playback
    let navigation: TeletextNavigation
    @ObservedObject private var language = LanguageStore.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { pageControls; links; backgroundButton }
            VStack(spacing: 4) {
                HStack { pageControls; backgroundButton }
                links
            }
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(.borderless)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.1))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    private var pageControls: some View {
        HStack(spacing: 8) {
            Text(verbatim: navigation.entry).monospacedDigit()
                .accessibilityLabel(L10n.text("teletextPageEntry"))
                .accessibilityValue(navigation.entry)
                .help(L10n.text("teletextPageEntry"))
            Button("100") { playback.navigateTeletext(100) }
                .help(L10n.text("teletextIndex"))
                .accessibilityLabel(L10n.text("teletextIndex"))
        }
    }

    private var links: some View {
        HStack(spacing: 8) {
            ForEach(TeletextLink.allCases, id: \.self) { link in
                Button { playback.navigateTeletext(link.key) } label: {
                    HStack(spacing: 4) {
                        Circle().fill(link.color).frame(width: 8, height: 8)
                        Text(L10n.text(link.labelKey))
                    }
                }
                .accessibilityLabel(L10n.text(link.labelKey))
            }
        }
    }

    private var backgroundButton: some View {
        let action = L10n.text(navigation.opaque ? "teletextMakeTransparent" : "teletextMakeOpaque")
        return Button(action: playback.toggleTeletextBackground) {
            Image(systemName: "square.lefthalf.filled").frame(width: 24, height: 20)
        }
        .help(action).accessibilityLabel(action)
    }
}

private extension TeletextLink {
    var labelKey: String {
        switch self {
        case .red: "teletextRed"
        case .green: "teletextGreen"
        case .yellow: "teletextYellow"
        case .blue: "teletextBlue"
        }
    }
    var color: Color {
        switch self {
        case .red: .red
        case .green: .green
        case .yellow: .yellow
        case .blue: .blue
        }
    }
}
