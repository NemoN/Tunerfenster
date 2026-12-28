import Foundation

enum AudioPreference {
    static let languageKey = "automaticAudioLanguage"

    static func target(tracks: [PlaybackTrack], manual: String?, manualID: Int32?, language: String) -> Int32? {
        if manual == SubtitlePreference.off { return -1 }
        if let manual {
            let matches = tracks.filter { $0.id >= 0 && $0.name == manual }
            if let exact = matches.first(where: { $0.id == manualID }) { return exact.id }
            if matches.count == 1 { return matches[0].id }
        }
        guard !language.isEmpty else { return nil }
        let matches = tracks.filter { $0.id >= 0 && PlaybackTrackLabels.languages(of: $0).contains(language) }
        // Prefer the regular soundtrack over an accessibility mix in the same language.
        return (matches.first {
            let name = $0.name.lowercased()
            return !name.contains("audio description") && !name.contains("hearing impaired")
        } ?? matches.first)?.id
    }
}

enum PlaybackTrackLabels {
    static func languages(of track: PlaybackTrack) -> [String] {
        let codes = track.language.map(languageCodes) ?? []
        if !codes.isEmpty { return codes }
        let name = track.name.lowercased()
        if name.hasSuffix("]"), let bracket = name.lastIndex(of: "[") {
            return languageCodes(String(name[name.index(after: bracket)..<name.index(before: name.endIndex)]))
        }
        return languageCodes(name)
    }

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

    struct Label: Equatable {
        let title: String
        var detail: String? = nil
        var fullTitle: String { detail.map { title + " [ " + $0 + " ]" } ?? title }
    }

    static func labels(_ tracks: [PlaybackTrack], subtitles: Bool, language: AppLanguage) -> [Int32: Label] {
        var counts: [String: Int] = [:]
        var result: [Int32: Label] = [:]
        for track in tracks {
            var label = label(track, subtitles: subtitles, language: language)
            let base = label.fullTitle
            let count = (counts[base] ?? 0) + 1
            counts[base] = count
            if count > 1 {
                let number = text("trackNumber", [String(count)], language)
                label.detail = label.detail.map { $0 + " · " + number } ?? number
            }
            result[track.id] = label
        }
        return result
    }

    static func titles(_ tracks: [PlaybackTrack], subtitles: Bool, language: AppLanguage) -> [Int32: String] {
        labels(tracks, subtitles: subtitles, language: language).mapValues(\.fullTitle)
    }

    private static func text(_ key: String, _ args: [String] = [], _ language: AppLanguage) -> String {
        L10n.text(key, arguments: args, language: language)
    }

    static func title(_ track: PlaybackTrack, subtitles: Bool, language: AppLanguage) -> String {
        label(track, subtitles: subtitles, language: language).fullTitle
    }

    private static func label(_ track: PlaybackTrack, subtitles: Bool, language: AppLanguage) -> Label {
        if track.id == -1 { return Label(title: text("trackOff", [], language)) }
        let original = track.name
        if let number = original.wholeMatch(of: #/(?i)track\s+(\d+)/#) {
            return Label(title: text("trackNumber", [String(number.1)], language))
        }
        let pattern = #"^(.+?)\s*-\s*\[([^\]]+)\]$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)),
              let descriptionRange = Range(match.range(at: 1), in: original),
              let languageRange = Range(match.range(at: 2), in: original) else { return Label(title: original) }
        let description = String(original[descriptionRange]).trimmingCharacters(in: .whitespaces).lowercased()
        guard let languageName = languageName(String(original[languageRange]), language: language) else { return Label(title: original) }
        let detail: String?
        if description.range(of: #"^track\s+\d+$"#, options: .regularExpression) != nil {
            detail = nil
        } else {
            switch (subtitles, description) {
            case (false, "audio description for the visually impaired"): detail = text("trackAudioDescription", [], language)
            case (false, "clean audio for the hearing impaired"): detail = text("trackClearAudio", [], language)
            case (true, "dvb subtitles: hearing impaired"): detail = text("trackHearingImpaired", [], language)
            case (true, "dvb subtitles"): detail = text("trackSubtitles", [], language)
            case (true, "teletext"), (true, "teletext subtitles"): detail = text("trackTeletext", [], language)
            case (true, "teletext subtitles: hearing impaired"): detail = text("trackTeletextHearingImpaired", [], language)
            default: return Label(title: original)
            }
        }
        return Label(title: languageName, detail: detail)
    }
}
