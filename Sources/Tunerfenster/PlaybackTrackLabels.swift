import Foundation

enum PlaybackTrackLabels {
    private static let englishLanguageCodes: [String: String] = {
        let english = Locale(identifier: "en")
        var codes: [String: String] = [:]
        for code in Locale.LanguageCode.isoLanguageCodes {
            let identifier = code.identifier
            if let name = english.localizedString(forLanguageCode: identifier) {
                codes[name.lowercased()] = identifier
            }
        }
        return codes
    }()

    static func languageCodes(_ value: String) -> [String] {
        let english = Locale(identifier: "en")
        return value.split(separator: ",").compactMap { part in
            let raw = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let code = englishLanguageCodes[raw] ?? raw
            let language = Locale.LanguageCode(code)
            guard !["mul", "und", "mis", "zxx"].contains(code) else { return nil }
            if let known = language.identifier(.alpha2) ?? language.identifier(.alpha3) { return known }
            // Older broadcasts often use bibliographic codes such as ger, fre or dut.
            guard let name = english.localizedString(forLanguageCode: code),
                  let alias = englishLanguageCodes[name.lowercased()] else { return nil }
            let standard = Locale.LanguageCode(alias)
            return standard.identifier(.alpha2) ?? standard.identifier(.alpha3)
        }
    }

    private static func languageName(_ raw: String, language: AppLanguage) -> String? {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw == "mul" || raw == "multiple languages" { return text("trackMultilingual", [], language) }
        if raw == "mis" || raw == "und" { return text("trackUnknownLanguage", [], language) }
        let components = raw.split(separator: ",", omittingEmptySubsequences: false)
        if components.count > 1 {
            let names = components.compactMap { languageName(String($0), language: language) }
            guard names.count == components.count else { return nil }
            var unique: [String] = []
            for name in names where !unique.contains(name) { unique.append(name) }
            return unique.joined(separator: ", ")
        }
        let code = englishLanguageCodes[raw] ?? raw
        guard code.range(of: #"^[a-z]{2,3}$"#, options: .regularExpression) != nil,
              let name = language.locale.localizedString(forLanguageCode: code) else { return nil }
        return name.prefix(1).uppercased(with: language.locale) + name.dropFirst()
    }

    static func titles(_ tracks: [PlaybackTrack], subtitles: Bool, language: AppLanguage) -> [Int32: String] {
        var counts: [String: Int] = [:]
        var result: [Int32: String] = [:]
        for track in tracks {
            let base = title(track, subtitles: subtitles, language: language)
            let count = (counts[base] ?? 0) + 1
            counts[base] = count
            result[track.id] = count == 1 ? base : base + " [ " + text("trackNumber", [String(count)], language) + " ]"
        }
        return result
    }

    private static func text(_ key: String, _ args: [String] = [], _ language: AppLanguage) -> String {
        L10n.text(key, arguments: args, language: language)
    }

    static func title(_ track: PlaybackTrack, subtitles: Bool, language: AppLanguage) -> String {
        if track.id == -1 { return text("trackOff", [], language) }
        let original = track.name
        let pattern = #"^(.+?)\s*-\s*\[([^\]]+)\]$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)),
              let descriptionRange = Range(match.range(at: 1), in: original),
              let languageRange = Range(match.range(at: 2), in: original) else { return original }
        let description = String(original[descriptionRange]).trimmingCharacters(in: .whitespaces).lowercased()
        guard let languageName = languageName(String(original[languageRange]), language: language) else { return original }
        let detail: String?
        if description.range(of: #"^track\s+\d+$"#, options: .regularExpression) != nil {
            detail = nil
        } else {
            switch (subtitles, description) {
            case (false, "audio description for the visually impaired"): detail = text("trackAudioDescription", [], language)
            case (false, "clean audio for the hearing impaired"): detail = text("trackClearAudio", [], language)
            case (true, "dvb subtitles: hearing impaired"): detail = text("trackHearingImpaired", [], language)
            case (true, "dvb subtitles"): detail = text("trackSubtitles", [], language)
            case (true, "teletext"): detail = text("trackTeletext", [], language)
            default: return original
            }
        }
        return detail.map { languageName + " [ " + $0 + " ]" } ?? languageName
    }
}
