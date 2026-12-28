import AppKit
import XCTest
@testable import Tunerfenster

final class InterfaceLanguageTests: XCTestCase {
    func testGermanAndEnglishCataloguesCoverInterfaceKeysWithoutDuplicates() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Tunerfenster")
        var keys = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            for match in code.matches(of: #/(?:L10n\.text|\.message|\.context)\("([^"]+)"\s*[,)]/#) {
                keys.insert(String(match.1))
            }
        }
        XCTAssertGreaterThan(keys.count, 400)
        keys.formUnion(AppShortcut.allCases.map(\.rawValue))
        keys.formUnion(BrowserListStyle.allCases.map(\.rawValue))
        keys.formUnion(TitlePictureStyle.allCases.map(\.rawValue))
        keys.formUnion(GlobalSearch.Period.allCases.map(\.rawValue))
        keys.formUnion(GlobalSearch.Order.allCases.map(\.rawValue))
        keys.formUnion(GlobalSearchHit.Kind.allCases.map(\.titleKey))
        keys.formUnion(RecordingSort.allCases.map(\.labelKey))
        keys.formUnion(RecordingSort.allCases.map { "sortField" + $0.field.rawValue.capitalized })
        keys.formUnion(RecordingNotice.allCases.map { "recordingNotice_" + $0.rawValue })
        keys.formUnion(ServiceCheck.allCases.map { "check_" + $0.rawValue })
        keys.formUnion(ViewingMode.allCases.map { $0.rawValue + "Mode" })
        keys.formUnion(AppAccent.allCases.map { "accent_" + $0.rawValue })
        keys.formUnion(AppAppearance.allCases.map { "appearance" + $0.rawValue.capitalized })
        keys.formUnion(TimeshiftMode.allCases.map { "timeshiftMode" + $0.rawValue.capitalized })
        keys.formUnion((0...3).map { "ruleBroadcast" + String($0) })
        for section in RecordingManagementSection.allCases {
            keys.insert("management_" + section.rawValue)
            keys.insert("managementEmpty_" + section.rawValue)
        }
        for language in [AppLanguage.german, .english] {
            let table = L10n.translations(for: language)
            XCTAssertEqual(keys.subtracting(table.keys), [], language.name)
            let file = sources.appendingPathComponent("Resources/\(language.rawValue).lproj/Localizable.strings")
            let raw = try String(contentsOf: file, encoding: .utf8)
            let entries = raw.matches(of: #/(?m)^\s*"([^"]+)"\s*=/#).map { String($0.1) }
            XCTAssertEqual(entries.count, Set(entries).count, "Duplicate entry in \(language.name)")
            XCTAssertEqual(Set(entries), Set(table.keys))
        }
    }

    @MainActor func testNativeMenuSwitchesInBothDirectionsWithoutChangingCommands() {
        let menu = NSMenu(title: "Ablage")
        let close = menu.addItem(withTitle: "Schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        close.attributedTitle = NSAttributedString(string: "Schließen", attributes: [.font: NSFont.menuFont(ofSize: 13)])
        let item = menu.addItem(withTitle: "Bewegen & Skalieren", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: item.title)
        item.submenu = submenu
        submenu.addItem(withTitle: "Oben links", action: nil, keyEquivalent: "")
        for language in [AppLanguage.english, .german, .english] {
            NativeMenuTranslation.apply(to: menu, language: language)
            XCTAssertEqual(menu.title, language == .english ? "File" : "Ablage")
            XCTAssertEqual(close.title, language == .english ? "Close" : "Schließen")
            XCTAssertEqual(close.attributedTitle?.string, close.title)
            XCTAssertNotNil(close.attributedTitle?.attribute(.font, at: 0, effectiveRange: nil))
            XCTAssertEqual(close.accessibilityTitle(), close.title)
            XCTAssertEqual(close.accessibilityLabel(), close.title)
            XCTAssertEqual(submenu.items.first?.title, language == .english ? "Top Left" : "Oben links")
            XCTAssertEqual(close.action, #selector(NSWindow.performClose(_:)))
            XCTAssertEqual(close.keyEquivalent, "w")
        }
        XCTAssertEqual(NativeMenuTranslation.title("Einstellungen …", language: .english), "Settings…")
        XCTAssertEqual(NativeMenuTranslation.title("„Tunerfenster“ beenden", language: .english), "Quit Tunerfenster")
        XCTAssertEqual(NativeMenuTranslation.title("Auf „Display“ bewegen", language: .english), "Move to Display")
        XCTAssertEqual(NativeMenuTranslation.windowTitle("Links", language: .english), "Links")
        XCTAssertEqual(NativeMenuTranslation.windowTitle("Tunerfenster-Einstellungen", language: .english), "Tunerfenster Settings")
        XCTAssertEqual(NativeMenuTranslation.windowTitle("Tunerfenster Settings", language: .german), "Tunerfenster-Einstellungen")
    }

    func testGenericTrackNamesFollowTheInterfaceLanguage() {
        let track = PlaybackTrack(id: 1, name: "Track 1")
        XCTAssertEqual(PlaybackTrackLabels.title(track, subtitles: false, language: .german), "Spur 1")
        XCTAssertEqual(PlaybackTrackLabels.title(track, subtitles: false, language: .english), "Track 1")
        let custom = PlaybackTrack(id: 2, name: "Track 2 – Commentary")
        XCTAssertEqual(PlaybackTrackLabels.title(custom, subtitles: true, language: .german), custom.name)
    }

    @MainActor func testSystemMenuCanRepopulateBeforeEachTranslation() {
        final class SystemCommands: NSObject, NSMenuDelegate {
            @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
                menu.removeAllItems()
                menu.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            }
        }
        let menu = NSMenu(title: "Bearbeiten")
        let commands = SystemCommands()
        let translator = LocalizedMenuDelegate(original: commands) { .english }
        menu.delegate = translator
        for _ in 0..<3 {
            translator.menuNeedsUpdate(menu)
            XCTAssertEqual(menu.items.first?.title, "Copy")
            XCTAssertEqual(menu.items.first?.keyEquivalent, "c")
        }
        withExtendedLifetime(commands) {}
    }

    func testShortcutHintsFollowCustomKeysAndMenuTitlesOmitThem() throws {
        let data = try JSONEncoder().encode([AppShortcut.search.rawValue: "s", AppShortcut.pause.rawValue: "8"])
        XCTAssertEqual(AppShortcut.pause.help("Pause", shortcuts: data), "Pause (⌃⌥⌘8)")
        XCTAssertEqual(AppShortcut.search.help("Suche", shortcuts: data), "Suche (⌃⌥⌘S)")
        XCTAssertEqual(AppShortcut.refresh.help("Refresh", shortcuts: data), "Refresh (⌘R)")
        for language in [AppLanguage.english, .german] {
            for shortcut in AppShortcut.allCases {
                XCTAssertFalse(L10n.text(shortcut.rawValue, arguments: [], language: language).contains("⌘"))
            }
        }
    }

    func testSingularAndPluralInLabelsAndAccessibilityHelp() {
        for (language, noun) in [(AppLanguage.german, "Sendung"), (.english, "programme")] {
            let one = L10n.count(1, one: "guideCountOne", many: "guideCount", language: language)
            XCTAssertEqual(one, "1 " + noun)
            for count in [0, 2, 102] {
                XCTAssertEqual(L10n.count(count, one: "guideCountOne", many: "guideCount", language: language),
                               "\(count) " + noun + (language == .german ? "en" : "s"))
            }
            for (singular, plural) in [("timeshiftBehindOne", "timeshiftBehind"), ("commercialTimelineOne", "commercialTimelineHelp"),
                                       ("serverIssueCountOne", "serverIssueCount")] {
                XCTAssertTrue(L10n.count(1, one: singular, many: plural, language: language).hasPrefix("1 "))
                XCTAssertTrue(L10n.count(2, one: singular, many: plural, language: language).hasPrefix("2 "))
            }
        }
    }

    func testErrorsRemainTranslatableAfterTheOriginalOperation() {
        let failure = SavedRecording(uuid: "failed", status: "Recording failed: No signal").recordingFailure
        XCTAssertEqual(failure.description(language: .english), "The tuner could not receive a usable signal.")
        XCTAssertEqual(failure.description(language: .german), "Der Tuner hatte kein verwertbares Signal.")
        let missing = SavedRecording(uuid: "missing", status: "Datei fehlt").recordingFailure
        XCTAssertEqual(missing.description(language: .english), "The recording file is missing.")
        let custom = SavedRecording(uuid: "custom", status: "E-10: 12%").recordingFailure
        XCTAssertEqual(custom.description(language: .german), "TVHeadend meldet „E-10: 12%“.")
        let download = AppError.context("offlineDownloadError", .wrapping(CocoaError(.fileWriteOutOfSpace)))
        XCTAssertTrue(download.description(language: .german).contains("zu wenig Platz"))
        XCTAssertTrue(download.description(language: .english).contains("disk space"))
        let manual = AppError.wrapping(URLError(.cannotConnectToHost))
        XCTAssertFalse(manual.description(language: .english).contains("retry automatically"))
        XCTAssertFalse(manual.description(language: .german).contains("automatisch erneut"))
    }

    func testForecastUsesSelectedLanguageServerTimeAndClock() {
        let date = Date(timeIntervalSince1970: 0)
        let zone = TimeZone(secondsFromGMT: -3600)!
        let german = L10n.dateTime(date, zone: zone, language: .german, clock: .twentyFourHour)
        let english = L10n.dateTime(date, zone: zone, language: .english, clock: .twelveHour)
        XCTAssertTrue(german.contains("1969") && german.contains("23:00"), german)
        XCTAssertTrue(english.contains("Dec") && english.contains("11:00") && english.lowercased().contains("pm"), english)
    }
}
