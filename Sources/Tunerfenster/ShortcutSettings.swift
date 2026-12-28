import SwiftUI

enum AppShortcut: String, CaseIterable {
    case search = "globalSearchTitle", live = "timeshiftLive", pause = "recordingTogglePause"
    case newWindow = "newTVWindow", refresh = "refresh", mosaic = "mosaicMode", tv = "tvMode"
    case epg = "epgMode", recordings = "recordingsMode"

    var standard: String {
        switch self {
        case .search: "k"
        case .live: "l"
        case .pause: "p"
        case .newWindow: "n"
        case .refresh: "r"
        case .mosaic: "1"
        case .tv: "2"
        case .epg: "3"
        case .recordings: "4"
        }
    }

    static let choices = "abcdefghijklmnopqrstuvwxyz0123456789".map(String.init)
    func value(_ data: Data) -> String {
        guard let map = try? JSONDecoder().decode([String: String].self, from: data),
              let key = map[rawValue], Self.choices.contains(key) else { return "" }
        return key
    }

    func help(_ title: String, shortcuts: Data) -> String {
        let custom = value(shortcuts)
        let keys = custom.isEmpty ? "⌘" + standard.uppercased() : "⌃⌥⌘" + custom.uppercased()
        return title + " (" + keys + ")"
    }

    func shortcut(_ data: Data) -> KeyboardShortcut {
        let custom = value(data)
        return KeyboardShortcut(KeyEquivalent(Character(custom.isEmpty ? standard : custom)),
                                modifiers: custom.isEmpty ? .command : [.command, .control, .option])
    }
}

struct ShortcutSettings: View {
    @AppStorage("customShortcuts") private var data = Data()
    var body: some View {
        DisclosureGroup(L10n.text("ownShortcuts")) {
            Form {
                ForEach(AppShortcut.allCases, id: \.self) { action in
                    Picker(L10n.text(action.rawValue), selection: binding(action)) {
                        Text("⌘" + action.standard.uppercased()).tag("")
                        ForEach(AppShortcut.choices, id: \.self) { key in
                            Text("⌃⌥⌘" + key.uppercased()).tag(key)
                                .disabled(AppShortcut.allCases.contains { $0 != action && $0.value(data) == key })
                        }
                    }
                }
            }
        }
    }

    private func binding(_ action: AppShortcut) -> Binding<String> {
        Binding(get: { action.value(data) }, set: { value in
            var values = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
            values[action.rawValue] = value
            data = (try? JSONEncoder().encode(values)) ?? Data()
        })
    }
}
