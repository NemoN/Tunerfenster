import SwiftUI

struct SubtitleLanguageSettings: View {
    let language: AppLanguage
    @AppStorage(SubtitlePreference.languageKey) private var selection = ""
    @AppStorage(AudioPreference.languageKey) private var audio = ""

    var body: some View {
        Text(L10n.text("audioTracks")).font(.headline)
        TrackLanguagePicker(language: language, selection: $audio, key: AudioPreference.languageKey, fallback: "audioDefault")
        Text(L10n.text("audioPreferenceNote")).font(.caption).foregroundStyle(.secondary)
        Divider()
        Text(L10n.text("subtitleTracks")).font(.headline)
        TrackLanguagePicker(language: language, selection: $selection, key: SubtitlePreference.languageKey, fallback: "trackOff")
        Text(L10n.text("subtitlePreferenceNote")).font(.caption).foregroundStyle(.secondary)
    }
}

private struct TrackLanguagePicker: View {
    let language: AppLanguage
    @Binding var selection: String
    let key: String
    let fallback: String
    private struct Option: Identifiable {
        let id: String
        let title: String
    }

    private static let common = ["de", "en", "fr", "it", "nl", "es"]
    private static let lists = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.map { language in
        let codes = Set(Locale.LanguageCode.isoLanguageCodes.compactMap { $0.identifier(.alpha2) ?? $0.identifier(.alpha3) })
            .subtracting(["mul", "und", "mis", "zxx"] + common)
        let options = codes.compactMap { code in
            language.locale.localizedString(forLanguageCode: code).map { Option(id: code, title: $0) }
        }.sorted { $0.title.compare($1.title, options: .caseInsensitive, locale: language.locale) == .orderedAscending }
        let groups = Dictionary(grouping: options) { String($0.title.prefix(1)).uppercased(with: language.locale) }
        return (language, groups.sorted { $0.key < $1.key })
    })

    var body: some View {
        HStack {
            Text(L10n.text(key))
            Menu(selection.isEmpty ? L10n.text(fallback) : title(selection)) {
                option("", title: L10n.text(fallback))
                Divider()
                ForEach(Self.common, id: \.self) { code in option(code, title: title(code)) }
                Menu(L10n.text("otherSubtitleLanguages")) {
                    ForEach(Self.lists[language] ?? [], id: \.key) { group in
                        Menu(group.key) {
                            ForEach(group.value) { item in option(item.id, title: item.title) }
                        }
                    }
                }
            }
            .fixedSize()
            .accessibilityIdentifier(key)
            .accessibilityLabel(L10n.text(key))
            .accessibilityValue(selection.isEmpty ? L10n.text(fallback) : title(selection))
        }
    }

    private func title(_ code: String) -> String { language.locale.localizedString(forLanguageCode: code) ?? code }

    private func option(_ code: String, title: String) -> some View {
        Button {
            selection = code
        } label: {
            if code == selection { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}
