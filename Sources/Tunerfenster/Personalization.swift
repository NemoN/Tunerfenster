import SwiftUI

enum AppAccent: String, CaseIterable {
    case blue, teal, purple, orange, system
    var native: NSColor {
        switch self {
        case .blue: .systemBlue
        case .teal: .systemTeal
        case .purple: .systemPurple
        case .orange: .systemOrange
        case .system: .controlAccentColor
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage("launchSection") private var launch = ""
    @AppStorage("appAccent") private var accent = AppAccent.blue
    @AppStorage("channelLogoPercent") private var logos = 100.0
    @AppStorage("showQuality") private var quality = true
    @AppStorage("workspaceZoom") private var zoom = 100
    @AppStorage("interfaceTextSize") private var fontSize = 13.0
    var body: some View {
        Form {
            Picker(L10n.text("launchSection"), selection: $launch) {
                Text(L10n.text("resumeSection")).tag("")
                ForEach(ViewingMode.allCases) { mode in Text(mode.title).tag(mode.rawValue) }
            }
            Picker(L10n.text("accentChoice"), selection: $accent) {
                ForEach(AppAccent.allCases, id: \.self) { item in
                    HStack { Circle().fill(Color(nsColor: item.native)).frame(width: 10, height: 10)
                        Text(L10n.text("accent_" + item.rawValue)) }.tag(item)
                }
            }
            Stepper(L10n.text("logoSize", String(Int(logos))), value: $logos, in: 65...115, step: 5)
            Stepper(L10n.text("textSize", String(Int(fontSize))), value: $fontSize, in: 11...18)
            Stepper(L10n.text("interfaceScale", String(zoom)), value: $zoom, in: 80...135, step: 5)
            Toggle(L10n.text("showQuality"), isOn: $quality)
        }
    }
}
