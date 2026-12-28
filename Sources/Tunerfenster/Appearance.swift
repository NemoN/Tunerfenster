import AppKit
import SwiftUI

enum ChannelDisplayPreferences {
    static let tvDrawerLogosOnly = "tvDrawerLogosOnly"
    static let guideLogosOnly = "hideGuideChannelNames"
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let preferenceKey = "appAppearance"
    var id: String { rawValue }
    var title: String { L10n.text("appearance" + rawValue.capitalized) }
    var next: AppAppearance {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }
    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func apply() {
        switch self {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

struct AppearanceButton: View {
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system
    @ObservedObject private var language = LanguageStore.shared

    var body: some View {
        Button {
            appearance = appearance.next
        } label: {
            Label(L10n.text("appearance"), systemImage: appearance.symbol)
        }
        .labelStyle(.iconOnly)
        .help(L10n.text("appearanceCycle", appearance.title, appearance.next.title))
        .accessibilityLabel(L10n.text("appearance"))
        .accessibilityValue(appearance.title)
    }
}

/// Shared by the SwiftUI workspaces and the AppKit programme grid.
enum WorkspacePalette {
    static let ink = pair(0x141519, 0xEEF2F7)
    static let canvas = pair(0xFDFDFE, 0x10151C)
    static let panel = pair(0xFEFEFE, 0x1B222C)
    static let detailPanelTop = pair(0xFFFFFF, 0x1B222C, contrastLight: 0xE2E7EE)
    static let detailPanelBottom = pair(0xF6F8FB, 0x1B222C, contrastLight: 0xE2E7EE)
    static let searchField = pair(0xFEFEFF, 0x151C25)
    static let control = pair(0xFEFEFF, 0x283340)
    static let chromeTop = pair(0xF6F7F9, 0x252E39)
    static let chromeBottom = pair(0xEDF0F4, 0x1F2731)
    static let idle = pair(0xE9EAEE, 0x26313D)
    static let border = pair(0xD8DEE7, 0x364351, contrastLight: 0x7B8290, contrastDark: 0x989FAB)
    static let panelBorder = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .clear : border
    }
    static let controlBorder = pair(0xCAD0DB, 0x556578, contrastLight: 0x767D89, contrastDark: 0xABB2BC)
    static let secondary = pair(0x3E4657, 0xC6D3E2)
    static let onAir = pair(0xE7F0FB, 0x2B3C4E)
    static let upcoming = pair(0xF2F5F9, 0x202934)
    static let live = pair(0xEE0029, 0xFF8B98)
    private static let videoLiveRed = 0xD40028
    static let videoLiveBadge = pair(videoLiveRed, videoLiveRed)
    static let programmeLive = pair(videoLiveRed, videoLiveRed, contrastLight: 0xC50025)
    static let recordingSymbol = pair(0xB30F17, 0xFF8B98, contrastDark: 0xFFC1C9)
    static let recordingPulse = pair(0x8C080D, 0xE77F8D, contrastDark: 0xFFAFBB)
    static let timeBadge = pair(0xD40028, 0xA13849, contrastDark: 0x852D3D)
    static let connected = pair(0x00B626, 0x78CA9D)

    static var detailPanelFill: LinearGradient {
        LinearGradient(colors: [Color(nsColor: detailPanelTop), Color(nsColor: detailPanelBottom)],
                       startPoint: .top, endPoint: .bottom)
    }

    static var chrome: LinearGradient {
        LinearGradient(colors: [Color(nsColor: chromeTop), Color(nsColor: chromeBottom)],
                       startPoint: .top, endPoint: .bottom)
    }

    static func pair(_ light: Int, _ dark: Int, contrastLight: Int? = nil, contrastDark: Int? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb: Int
            switch appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua]) {
            case .accessibilityHighContrastDarkAqua: rgb = contrastDark ?? dark
            case .accessibilityHighContrastAqua: rgb = contrastLight ?? light
            case .darkAqua: rgb = dark
            default: rgb = light
            }
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}

/// Native tint is intended for system controls. Text, outlines and white-on-color
/// actions need different shades of the same accent on our own surfaces.
struct WorkspaceAccent {
    let link, button, tab, selection, text, outline: NSColor
    private typealias P = WorkspacePalette

    fileprivate static let blue = WorkspaceAccent(
        link: P.pair(0x0063ED, 0x92C2FF, contrastLight: 0x0049B8, contrastDark: 0xA8D1FF),
        button: P.pair(0x0063ED, 0x3669A3), tab: P.pair(0xCFE3FD, 0x314962),
        selection: P.pair(0xD8E9FE, 0x36526E),
        text: P.pair(0x0053BF, 0xDDEBFF, contrastLight: 0x003988, contrastDark: 0xF2F7FF),
        outline: P.pair(0x0063ED, 0x83AFDB, contrastLight: 0x0049B8, contrastDark: 0xBEDDFF))

    fileprivate static let teal = WorkspaceAccent(
        link: P.pair(0x00696D, 0x80DFDC), button: P.pair(0x006E72, 0x006E72),
        tab: P.pair(0xC6EAE9, 0x1C4A4D), selection: P.pair(0xD4EEED, 0x235556),
        text: P.pair(0x005A5D, 0xD2FCFA), outline: P.pair(0x007579, 0x79CFCC))

    fileprivate static let purple = WorkspaceAccent(
        link: P.pair(0x7635B0, 0xD4B0FF), button: P.pair(0x7837B4, 0x7941AB),
        tab: P.pair(0xE9DAFC, 0x48365E), selection: P.pair(0xEFE2FF, 0x53416C),
        text: P.pair(0x642698, 0xF3E6FF), outline: P.pair(0x8145B8, 0xC79EFA))

    fileprivate static let orange = WorkspaceAccent(
        link: P.pair(0xA34200, 0xFFBB80), button: P.pair(0xAB4800, 0xA34C10),
        tab: P.pair(0xFFE0C6, 0x583B27), selection: P.pair(0xFFE8D3, 0x65452E),
        text: P.pair(0x8B3900, 0xFFEEDA), outline: P.pair(0xAE510B, 0xF4AE71))

    /// macOS can supply a very light or dark accent, including graphite.
    fileprivate static let system: WorkspaceAccent = {
        func shade(_ light: CGFloat, _ dark: CGFloat) -> NSColor {
            NSColor(name: nil) { appearance in
                var rgb: NSColor?
                appearance.performAsCurrentDrawingAppearance {
                    rgb = NSColor.controlAccentColor.usingColorSpace(.sRGB)
                }
                guard let rgb else { return .labelColor }
                let amount = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                func mix(_ channel: CGFloat) -> CGFloat { channel * (1 - abs(amount)) + max(0, amount) }
                return NSColor(srgbRed: mix(rgb.redComponent), green: mix(rgb.greenComponent),
                               blue: mix(rgb.blueComponent), alpha: 1)
            }
        }
        return WorkspaceAccent(link: shade(-0.54, 0.72), button: shade(-0.56, -0.56),
                               tab: shade(0.85, -0.73), selection: shade(0.88, -0.70),
                               text: shade(-0.65, 0.92), outline: shade(-0.56, 0.73))
    }()
}

extension AppAccent {
    var workspace: WorkspaceAccent {
        switch self {
        case .blue: .blue
        case .teal: .teal
        case .purple: .purple
        case .orange: .orange
        case .system: .system
        }
    }
}

private enum WorkspaceAccentKey: EnvironmentKey {
    static let defaultValue = AppAccent.blue
}

extension EnvironmentValues {
    var workspaceAccent: AppAccent {
        get { self[WorkspaceAccentKey.self] }
        set { self[WorkspaceAccentKey.self] = newValue }
    }
}

struct DetailPanelBackground: View {
    var cornerRadius: CGFloat = 8
    var fill: NSColor = WorkspacePalette.panel
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color(nsColor: fill))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct DetailsHandleBackground: View {
    let sideBySide: Bool
    let highlighted: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Capsule().fill(Color(nsColor: .controlBackgroundColor))
            .overlay {
                if contrast == .increased || reduceTransparency {
                    Capsule().fill(Color.primary.opacity(highlighted ? 0.12 : 0.06))
                } else {
                    Capsule().fill(LinearGradient(stops: [
                        .init(color: .white.opacity(colorScheme == .dark ? (highlighted ? 0.14 : 0.07) : 0.03), location: 0),
                        .init(color: .clear, location: 0.5),
                        .init(color: .black.opacity(highlighted ? 0.08 : 0.04), location: 1)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .padding(sideBySide ? .horizontal : .vertical, 4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Keep the window appearance available to popovers opened from dark video controls.
private enum WorkspaceSchemeKey: EnvironmentKey {
    static let defaultValue = ColorScheme.light
}

extension EnvironmentValues {
    var workspaceScheme: ColorScheme {
        get { self[WorkspaceSchemeKey.self] }
        set { self[WorkspaceSchemeKey.self] = newValue }
    }
}

struct WorkspacePopover: ViewModifier {
    @Environment(\.workspaceScheme) private var scheme

    func body(content: Content) -> some View {
        content.buttonStyle(.automatic)
            .foregroundStyle(.primary)
            .environment(\.colorScheme, scheme)
    }
}

struct VideoBackdrop: View {
    var opacity: Double = 0.9
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Color.black.opacity(contrast == .increased || reduceTransparency ? 1 : opacity)
            .allowsHitTesting(false)
    }
}

struct VideoControlsBackground: View {
    let edge: VerticalEdge
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if contrast == .increased || reduceTransparency {
                Color.black
            } else {
                // Keep the entire fade outside the controls, even in a tall full-screen bar.
                let start: UnitPoint = edge == .bottom ? .top : .bottom
                let end: UnitPoint = edge == .bottom ? .bottom : .top
                let fade = LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: start, endPoint: end)
                    .frame(height: 24)
                VStack(spacing: 0) {
                    if edge == .bottom { fade }
                    LinearGradient(colors: [.black.opacity(0.78), .black.opacity(0.9)], startPoint: start, endPoint: end)
                    if edge == .top { fade }
                }
                .padding(edge == .bottom ? .top : .bottom, -24)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum ThemeColors {
    static let detailSecondary = Color(nsColor: NSColor(name: nil) { appearance in
        var color = NSColor.secondaryLabelColor
        appearance.performAsCurrentDrawingAppearance {
            color = NSColor.secondaryLabelColor.usingColorSpace(.sRGB) ?? NSColor.labelColor
        }
        return color.withAlphaComponent(max(color.alphaComponent, 0.6))
    })

    static let recording = Color(nsColor: WorkspacePalette.recordingSymbol)
    static let recordingPulse = Color(nsColor: WorkspacePalette.recordingPulse)
    static let active = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? WorkspacePalette.connected :
            NSColor(calibratedRed: 0.06, green: 0.40, blue: 0.18, alpha: 1)
    })

    static let warning = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemOrange :
            NSColor(calibratedRed: 0.62, green: 0.28, blue: 0.00, alpha: 1)
    })
}
