import Foundation

enum HLSQuality: String, Codable, CaseIterable, Sendable {
    case low = "240", medium = "360", standard = "576", source

    var title: String { self == .source ? L10n.text("hlsSourceResolution") : rawValue + "p" }
}

struct StreamingProfile: Equatable, Identifiable {
    static let remoteDefaultName = "h264-nvenc"
    struct Entry: Decodable {
        let key: String
        let val: String
    }

    let id: String
    let name: String
    let http: Bool
    let htsp: Bool

    var availableForRemote: Bool { http && name.caseInsensitiveCompare("pass") != .orderedSame }

    // The account-scoped list exposes profile names, not encoder settings.
    var explanation: String {
        switch name.lowercased() {
        case Self.remoteDefaultName: return L10n.text("profileNoteNVENC")
        case "pass": return L10n.text("profileNotePass")
        case "htsp": return L10n.text("profileNoteHTSP")
        case "matroska": return L10n.text("profileNoteMatroska")
        case "webtv-h264-aac-matroska": return L10n.text("profileNoteWebMatroska")
        case "webtv-h264-aac-mpegts": return L10n.text("profileNoteWebMPEGTS")
        case "webtv-h264-vorbis-mp4": return L10n.text("profileNoteWebMP4")
        case "webtv-vp8-vorbis-webm": return L10n.text("profileNoteWebM")
        case "audio": return L10n.text("profileNoteAudio")
        default: return L10n.text("profileNoteCustom")
        }
    }

    static func remoteSelection(id: String?, from profiles: [Self]) -> Self? {
        let available = profiles.filter(\.availableForRemote)
        if let id { return available.first { $0.id == id } }
        return available.first { $0.name == remoteDefaultName }
    }

    static func merge(http: [Entry], htsp: [Entry]) -> [Self] {
        let httpIDs = Set(http.map(\.key)), htspIDs = Set(htsp.map(\.key))
        return Dictionary(grouping: http + htsp, by: \.key).compactMap { id, entries in
            guard !id.isEmpty, let name = entries.first?.val else { return nil }
            return Self(id: id, name: name, http: httpIDs.contains(id), htsp: htspIDs.contains(id))
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
