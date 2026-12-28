import AppKit
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case german = "de"
    case french = "fr"
    case dutch = "nl"
    case spanish = "es"
    case italian = "it"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .english: "English (EN)"
        case .german: "Deutsch (DE)"
        case .french: "Français (FR)"
        case .dutch: "Nederlands (NL)"
        case .spanish: "Español (ES)"
        case .italian: "Italiano (IT)"
        }
    }
    var locale: Locale { Locale(identifier: ["de": "de_DE", "fr": "fr_FR", "nl": "nl_NL", "es": "es_ES", "it": "it_IT"][rawValue] ?? "en_GB") }
    var guideCode: String { ["de": "deu", "fr": "fra", "nl": "nld", "es": "spa", "it": "ita"][rawValue] ?? "eng" }
    var recordingCode: String { ["de": "ger", "fr": "fre", "nl": "dut", "es": "spa", "it": "ita"][rawValue] ?? "eng" }

    static func initial(defaults: UserDefaults = .standard, preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        if let value = defaults.string(forKey: "interfaceLanguage"), let language = AppLanguage(rawValue: value) { return language }
        for preference in preferredLanguages {
            if let code = Locale(identifier: preference).language.languageCode?.identifier,
               let match = AppLanguage(rawValue: code) { return match }
        }
        return .english
    }
}

enum ClockFormat: String, CaseIterable, Identifiable {
    case twentyFourHour, twelveHour
    static let preferenceKey = "clockFormat"
    var id: String { rawValue }
    static var current: ClockFormat {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(ClockFormat.init(rawValue:)) ?? .twentyFourHour
    }
    func locale(_ base: Locale) -> Locale {
        Locale(identifier: base.identifier + (self == .twelveHour ? "-u-hc-h12" : "-u-hc-h23"))
    }
}

enum L10n {
    static var language: AppLanguage { .initial() }

    static func translations(for language: AppLanguage) -> [String: String] {
        guard let folder = Bundle.module.url(forResource: language.rawValue, withExtension: "lproj"),
              let data = try? Data(contentsOf: folder.appendingPathComponent("Localizable.strings")),
              let result = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else { return [:] }
        return result
    }

    private static let english = translations(for: .english)
    private static let tables = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { ($0, translations(for: $0)) })

    static func text(_ key: String, _ arguments: String...) -> String {
        text(key, arguments: arguments, language: language)
    }

    static func text(_ key: String, arguments: [String], language: AppLanguage) -> String {
        let table = tables[language] ?? english
        let format = table[key] ?? english[key] ?? key
        return String(format: format, locale: language.locale, arguments: arguments)
    }

    static func count(_ value: Int, one: String, many: String, language: AppLanguage = language) -> String {
        text(value == 1 ? one : many, arguments: [String(value)], language: language)
    }

    static func dateTime(_ date: Date, zone: TimeZone, language: AppLanguage = language,
                         clock: ClockFormat = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                        locale: clock.locale(language.locale), timeZone: zone))
    }

    static func decimal(_ value: Double) -> String {
        String(format: "%.1f", locale: language.locale, value)
    }

    static func time(_ date: Date, seconds: Bool = true, format: ClockFormat = .current) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened)
            .locale(format.locale(language.locale)))
    }
}

@MainActor
final class LanguageStore: ObservableObject {
    static let shared = LanguageStore()
    private var menuObservers = [NSObjectProtocol]()
    private var translatingMenus = false
    @Published var language = AppLanguage.initial() {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "interfaceLanguage")
            // SwiftUI changes language immediately. macOS reads this app-specific
            // preference for native panels on the next launch.
            UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
            DispatchQueue.main.async { self.localizeNativeMenus() }
        }
    }

    private let delegates = NSMapTable<NSMenu, LocalizedMenuDelegate>.weakToStrongObjects()

    private init() {
        // Attach only to the main menu bar. A menu's item notifications also
        // fire halfway through SwiftUI's updates, while items are being removed.
        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            menuObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, !self.translatingMenus, let menu = note.object as? NSMenu,
                          menu === NSApp.mainMenu else { return }
                    self.localizeNativeMenus()
                }
            })
        }
        menuObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow else { return }
                self?.localizeWindow(window)
            }
        })
    }

    private func localizeWindow(_ window: NSWindow) {
        let title = NativeMenuTranslation.windowTitle(window.title, language: language)
        if title != window.title { window.title = title }
    }

    func localizeNativeMenus() {
        guard !translatingMenus, let bar = NSApp.mainMenu else { return }
        translatingMenus = true
        defer { translatingMenus = false }
        NativeMenuTranslation.apply(to: bar, language: language)
        for item in bar.items {
            guard let menu = item.submenu, let original = menu.delegate,
                  !(original is LocalizedMenuDelegate),
                  original.responds(to: #selector(NSMenuDelegate.menuNeedsUpdate(_:))) else { continue }
            let translator = LocalizedMenuDelegate(original: original) { L10n.language }
            delegates.setObject(translator, forKey: menu)
            menu.delegate = translator
        }
        for window in NSApp.windows { localizeWindow(window) }
    }
}
