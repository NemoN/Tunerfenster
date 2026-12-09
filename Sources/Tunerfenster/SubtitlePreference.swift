import Foundation

enum SubtitleSource {
    case channel(server: String?, id: String)
    case recording(server: String?, id: String)

    var preferenceKey: String? {
        switch self {
        case .channel(let server, let id): return SubtitlePreference.scope(server: server, item: "channel/" + id)
        case .recording(let server, let id): return SubtitlePreference.scope(server: server, item: "recording/" + id)
        }
    }
}

enum SubtitlePreference {
    static let languageKey = "automaticSubtitleLanguage"
    static let followSettings = "__automatic__"
    static let off = "__off__"

    static func scope(server: String?, item: String) -> String? {
        server.map { $0 + "\n" + item + "|subtitle" }
    }

    static func target(tracks: [PlaybackTrack], manual: String?, manualID: Int32?, language: String) -> Int32? {
        if let manual, manual != followSettings {
            if manual == off { return -1 }
            let matches = tracks.filter { $0.id >= 0 && $0.name == manual }
            return matches.first(where: { $0.id == manualID })?.id ?? matches.first?.id ?? -1
        }
        guard !language.isEmpty else { return nil }
        return tracks.first { track in
            guard track.id >= 0 else { return false }
            let name = track.name.lowercased()
            // The main teletext service opens the index page. Dedicated caption pages can be selected.
            if (track.isTeletext || name.hasPrefix("teletext -")) && !name.contains("subtitle") { return false }
            let codes = track.language.map(PlaybackTrackLabels.languageCodes) ?? []
            if !codes.isEmpty { return codes.contains(language) }
            // VLC also puts the broadcast language in the player-facing track name.
            if name.hasSuffix("]"), let bracket = name.lastIndex(of: "[") {
                let tag = name[name.index(after: bracket)..<name.index(before: name.endIndex)]
                return PlaybackTrackLabels.languageCodes(String(tag)).contains(language)
            }
            return PlaybackTrackLabels.languageCodes(name).contains(language)
        }?.id ?? -1
    }
}
