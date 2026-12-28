import XCTest
@testable import Tunerfenster

final class LocalizationTests: XCTestCase {
    func testCatalogsContainTheSameKeysAndMatchingFormatArguments() {
        let english = L10n.translations(for: .english)
        XCTAssertGreaterThan(english.count, 1000)
        func formats(_ text: String) -> [String] {
            text.matches(of: #/%(?:\d+\$@|@|%|.?)/#).map { String($0.output) }.sorted()
        }
        for language in AppLanguage.allCases {
            let table = L10n.translations(for: language)
            XCTAssertEqual(Set(english.keys), Set(table.keys), language.name)
            for (key, value) in table {
                let context = "\(language.rawValue)/\(key)"
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, context)
                XCTAssertEqual(formats(english[key] ?? ""), formats(value), context)
            }
        }
    }

    func testBothLanguagesRenderDynamicInterfaceMessages() {
        XCTAssertEqual(L10n.text("columnCount", arguments: ["4"], language: .english), "4 columns")
        XCTAssertEqual(L10n.text("columnCount", arguments: ["4"], language: .german), "4 Spalten")
        XCTAssertEqual(L10n.text("tunerCountOne", arguments: ["1"], language: .english), "1 tuner")
        XCTAssertEqual(L10n.text("tunerCountMany", arguments: ["14"], language: .english), "14 tuners")
        XCTAssertEqual(L10n.text("httpError", arguments: ["403", "status/inputs"], language: .english), "TVHeadend returned HTTP 403 for status/inputs.")
        XCTAssertEqual(L10n.text("httpError", arguments: ["403", "status/inputs"], language: .german), "TVHeadend antwortet mit HTTP 403 auf status/inputs.")
    }

    func testExistingErrorsCanBeRenderedAgainInAnotherLanguage() {
        let error = AppError.context("catalogUnavailable", .message("missingPermissions"))
        XCTAssertTrue(error.description(language: .english).hasPrefix("Channel list unavailable: Authentication"))
        XCTAssertTrue(error.description(language: .german).hasPrefix("Senderliste nicht verfügbar: Anmeldung"))
        let network = AppError.wrapping(URLError(.notConnectedToInternet), retrying: true)
        XCTAssertTrue(network.description(language: .english).contains("retry automatically"))
        XCTAssertTrue(network.description(language: .german).contains("automatisch erneut"))
    }

    func testLanguageSelectionIsAppSpecificAndHasAStableFallback() throws {
        let suite = "TunerfensterTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppLanguage.initial(defaults: defaults, preferredLanguages: ["de-DE"]), .german)
        XCTAssertEqual(AppLanguage.initial(defaults: defaults, preferredLanguages: ["fr-FR"]), .french)
        XCTAssertEqual(AppLanguage.initial(defaults: defaults, preferredLanguages: ["ja-JP", "es-MX"]), .spanish)
        XCTAssertEqual(AppLanguage.initial(defaults: defaults, preferredLanguages: ["sv-SE"]), .english)
        defaults.set("en", forKey: "interfaceLanguage")
        XCTAssertEqual(AppLanguage.initial(defaults: defaults, preferredLanguages: ["de-DE"]), .english)
        defaults.set("de", forKey: "interfaceLanguage")
        XCTAssertEqual(AppLanguage.initial(defaults: defaults, preferredLanguages: ["en-GB"]), .german)
    }
}
