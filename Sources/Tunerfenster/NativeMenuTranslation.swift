import AppKit

/// AppKit creates these commands in the language selected at launch. Translate
/// their captions in place so the original actions and key equivalents survive.
enum NativeMenuTranslation {
    private static let keys = [
        "menuFile", "close", "menuCloseAll", "menuEdit", "menuView", "menuWindow", "menuHelp",
        "menuServices", "menuUndo", "menuRedo", "menuCut", "menuCopy", "menuPaste", "menuPasteStyle",
        "menuDelete", "menuSelectAll", "menuMinimize", "menuMinimizeAll", "menuZoom", "menuZoomAll",
        "menuBringAll", "menuEnterFullScreen", "menuExitFullScreen", "menuShowToolbar", "menuHideToolbar",
        "menuCustomizeToolbar", "menuAbout", "settings", "settingsMenu", "menuHideApp", "menuHideOthers", "menuShowAll",
        "menuQuit", "menuAppHelp", "softwareUpdates", "receptionHistory", "globalSearchTitle"
    ]

    private static let lookup: [String: String] = {
        var result = [String: String]()
        for language in AppLanguage.allCases {
            let table = L10n.translations(for: language)
            for key in keys {
                if let title = table[key] { result[normalized(title)] = key }
            }
        }
        for (alias, key) in [
            "Tunerfenster ausblenden": "menuHideApp", "Tunerfenster beenden": "menuQuit",
            "Vollbild ein": "menuEnterFullScreen", "Vollbild aus": "menuExitFullScreen",
            "Preferences…": "settingsMenu", "Close Window": "close", "Fenster schließen": "close",
            "Close All Windows": "menuCloseAll", "Minimise": "menuMinimize", "Minimise All": "menuMinimizeAll"
        ] { result[normalized(alias)] = key }
        return result
    }()

    // Standard submenus inserted by macOS, including alternate commands
    // revealed by the Option key. Ignore titles supplied by external services.
    private static let systemTitles: [String: (de: String, en: String)] = {
        let pairs = [
            ("Beenden und Fenster beibehalten", "Quit and Keep Windows"),
            ("Beenden und Fenster schließen", "Quit and Close Windows"),
            ("Dienste-Einstellungen …", "Services Settings…"),
            ("Schreibtools", "Writing Tools"), ("Schreibtools anzeigen", "Show Writing Tools"),
            ("Korrekturlesen", "Proofread"), ("Umformulieren", "Rewrite"),
            ("Freundlich formulieren", "Make Friendly"), ("Sachlich formulieren", "Make Professional"),
            ("Kompakt formulieren", "Make Concise"), ("Zusammenfassen", "Summarize"),
            ("Hauptpunkte erstellen", "Create Key Points"), ("Liste erstellen", "Make List"),
            ("Tabelle erstellen", "Make Table"), ("Verfassen …", "Compose…"),
            ("Automatisch ausfüllen", "AutoFill"), ("Kontakt …", "Contact…"),
            ("Passwörter …", "Passwords…"), ("Kreditkarte …", "Credit Card…"),
            ("Diktat starten …", "Start Dictation…"), ("Diktat stoppen", "Stop Dictation"),
            ("Emoji & Symbole", "Emoji & Symbols"), ("Füllen", "Fill"), ("Zentriert", "Center"),
            ("Bewegen & Skalieren", "Move & Resize"), ("Hälften", "Halves"), ("Viertel", "Quarters"),
            ("Links", "Left"), ("Rechts", "Right"), ("Oben", "Top"), ("Unten", "Bottom"),
            ("Oben links", "Top Left"), ("Oben rechts", "Top Right"),
            ("Unten links", "Bottom Left"), ("Unten rechts", "Bottom Right"),
            ("Anordnen", "Arrange"), ("Links & Rechts", "Left & Right"), ("Rechts & Links", "Right & Left"),
            ("Oben & Unten", "Top & Bottom"), ("Unten & Oben", "Bottom & Top"),
            ("Links & Viertel", "Left & Quarters"), ("Rechts & Viertel", "Right & Quarters"),
            ("Oben & Viertel", "Top & Quarters"), ("Unten & Viertel", "Bottom & Quarters"),
            ("Zur vorherigen Größe wechseln", "Return to Previous Size"), ("Vollbildkachel", "Full Screen Tile"),
            ("Linke Bildschirmseite", "Left of Screen"), ("Rechte Bildschirmseite", "Right of Screen"),
            ("Aufräumen", "Arrange in Front"), ("Fenster aus Satz entfernen", "Remove Window from Set")
        ]
        var result = [String: (de: String, en: String)]()
        for pair in pairs {
            result[normalized(pair.0)] = pair
            result[normalized(pair.1)] = pair
        }
        return result
    }()

    private static func normalized(_ title: String) -> String {
        title.replacingOccurrences(of: " ", with: " ").replacingOccurrences(of: " …", with: "…")
    }

    static func title(_ original: String, language: AppLanguage) -> String {
        let name = normalized(original)
        if let key = lookup[name] { return L10n.text(key, arguments: [], language: language) }
        guard language == .english || language == .german else { return original }
        if let pair = systemTitles[name] { return language == .german ? pair.de : pair.en }
        if language == .english, name.hasPrefix("Auf „"), name.hasSuffix("“ bewegen") {
            return "Move to " + name.dropFirst(5).dropLast(9)
        }
        if language == .german, name.hasPrefix("Move to "), !name.hasPrefix("Move to New Window") {
            return "Auf „" + name.dropFirst(8) + "“ bewegen"
        }
        return original
    }

    static func windowTitle(_ original: String, language: AppLanguage) -> String {
        if ["Tunerfenster-Einstellungen", "Tunerfenster Settings", "Tunerfenster – Einstellungen", "Tunerfenster – Settings"].contains(original),
           language == .english || language == .german {
            return language == .english ? "Tunerfenster Settings" : "Tunerfenster-Einstellungen"
        }
        guard let key = lookup[normalized(original)],
              ["softwareUpdates", "globalSearchTitle", "menuAbout", "receptionHistory", "settings"].contains(key)
        else { return original }
        return L10n.text(key, arguments: [], language: language)
    }

    @MainActor static func apply(to menu: NSMenu, language: AppLanguage) {
        let translated = title(menu.title, language: language)
        if menu.title != translated { menu.title = translated }
        for item in menu.items where !item.isSeparatorItem {
            let text = title(item.title, language: language)
            if item.title != text { item.title = text }
            // SwiftUI supplies a separate accessibility title for standard
            // commands. Reading it here would recursively populate the menu.
            let name = normalized(text)
            if lookup[name] != nil || systemTitles[name] != nil {
                item.setAccessibilityTitle(text)
                item.setAccessibilityLabel(text)
            }
            if let attributed = item.attributedTitle, attributed.length > 0 {
                let caption = title(attributed.string, language: language)
                if caption != attributed.string {
                    let updated = NSMutableAttributedString(attributedString: attributed)
                    updated.replaceCharacters(in: NSRange(location: 0, length: updated.length), with: caption)
                    item.attributedTitle = updated
                }
            }
            if let submenu = item.submenu { apply(to: submenu, language: language) }
        }
    }
}

/// SwiftUI repopulates standard commands in menuNeedsUpdate, after the menu
/// bar was translated. Let it finish first, including shortcut validation.
final class LocalizedMenuDelegate: NSObject, NSMenuDelegate {
    private weak var original: NSMenuDelegate?
    private let language: @MainActor () -> AppLanguage

    init(original: NSMenuDelegate, language: @escaping @MainActor () -> AppLanguage) {
        self.original = original
        self.language = language
    }

    @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
        original?.menuNeedsUpdate?(menu)
        NativeMenuTranslation.apply(to: menu, language: language())
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }
}
