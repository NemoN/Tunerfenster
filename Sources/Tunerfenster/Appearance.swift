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
    static let blue = pair(0x0063ED, 0x92C2FF, contrastLight: 0x0049B8, contrastDark: 0xA8D1FF)
    static let primaryButton = pair(0x0063ED, 0x3669A3)
    static let tab = pair(0xCFE3FD, 0x314962)
    static let selection = pair(0xD8E9FE, 0x36526E)
    static let selectionText = pair(0x0063ED, 0xDDEBFF, contrastLight: 0x0049B8, contrastDark: 0xF2F7FF)
    static let selectionBorder = pair(0x0063ED, 0x83AFDB, contrastLight: 0x0049B8, contrastDark: 0xBEDDFF)
    static let onAir = pair(0xE7F0FB, 0x2B3C4E)
    static let upcoming = pair(0xF2F5F9, 0x202934)
    static let live = pair(0xEE0029, 0xFF8B98)
    private static let videoLiveRed = 0xD40028
    static let videoLiveBadge = pair(videoLiveRed, videoLiveRed)
    static let programmeLive = pair(videoLiveRed, videoLiveRed, contrastLight: 0xC50025)
    static let timeBadge = pair(0xEE0029, 0xA13849, contrastDark: 0x852D3D)
    static let connected = pair(0x00B626, 0x78CA9D)

    static var detailPanelFill: LinearGradient {
        LinearGradient(colors: [Color(nsColor: detailPanelTop), Color(nsColor: detailPanelBottom)],
                       startPoint: .top, endPoint: .bottom)
    }

    static var chrome: LinearGradient {
        LinearGradient(colors: [Color(nsColor: chromeTop), Color(nsColor: chromeBottom)],
                       startPoint: .top, endPoint: .bottom)
    }

    fileprivate static func pair(_ light: Int, _ dark: Int, contrastLight: Int? = nil, contrastDark: Int? = nil) -> NSColor {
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

struct VideoControlsBackground: View {
    let edge: VerticalEdge
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if contrast == .increased || reduceTransparency {
                Color.black
            } else {
                // The fade extends into the picture; the area directly behind
                // labels stays dark enough even over a white video frame.
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.78), location: 0.42),
                    .init(color: .black.opacity(0.90), location: 1)
                ], startPoint: edge == .bottom ? .top : .bottom,
                   endPoint: edge == .bottom ? .bottom : .top)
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

    static let recording = Color(nsColor: WorkspacePalette.pair(0xB30F17, 0xFF8B98, contrastDark: 0xFFC1C9))
    static let recordingPulse = Color(nsColor: WorkspacePalette.pair(0x8C080D, 0xE47887, contrastDark: 0xFFAFBB))
    static let active = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? WorkspacePalette.connected :
            NSColor(calibratedRed: 0.06, green: 0.40, blue: 0.18, alpha: 1)
    })

    static let warning = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemOrange :
            NSColor(calibratedRed: 0.62, green: 0.28, blue: 0.00, alpha: 1)
    })
}
