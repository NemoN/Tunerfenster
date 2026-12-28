import Foundation

struct PicturePreferences: Codable, Equatable, Sendable {
    enum Deinterlacing: String, Codable, CaseIterable {
        case auto, off, bob, yadif, yadif2x
        var state: Int32 { self == .auto ? -1 : (self == .off ? 0 : 1) }
        var mode: String { self == .off ? "auto" : rawValue }
        var title: String {
            switch self {
            case .auto: L10n.text("pictureAuto")
            case .off: L10n.text("pictureOff")
            case .bob: "Bob"
            case .yadif: "Yadif"
            case .yadif2x: "Yadif 2×"
            }
        }
    }

    enum Ratio: String, Codable, CaseIterable {
        case original = "", standard = "4:3", wide = "16:9", cinema = "21:9", film = "235:100", tall = "16:10"
        var title: String { self == .original ? L10n.text("pictureOriginal") : rawValue }
        var value: Double? {
            let pair = rawValue.split(separator: ":").compactMap { Double($0) }
            return pair.count == 2 ? pair[0] / pair[1] : nil
        }
    }

    static let key = "picturePreferences"
    static let changed = Notification.Name("PicturePreferencesChanged")
    var deinterlacing = Deinterlacing.auto
    var hardware = true
    var aspect = Ratio.original
    var crop = Ratio.original
    var delay = 0
    var delayUS: Int64 { Int64(min(5000, max(-5000, delay))) * 1000 }

    var options: [String] {
        var result = [":deinterlace=\(deinterlacing.state)", ":deinterlace-mode=\(deinterlacing.mode)"]
        if !hardware { result += [":avcodec-hw=none", ":codec=dvbsub,ffmpeg,any"] }
        return result
    }

    static func overrideKey(_ source: SubtitleSource?) -> String? {
        guard case .channel(let server?, let id) = source else { return nil }
        return "\(key).\(SettingsArchive.digest(Data(server.utf8))).\(id)"
    }

    static func read(_ source: SubtitleSource?, in defaults: UserDefaults) -> Self {
        for name in [overrideKey(source), key].compactMap({ $0 }) {
            if let data = defaults.data(forKey: name), var value = try? JSONDecoder().decode(Self.self, from: data) {
                value.delay = Int(value.delayUS / 1000)
                return value
            }
        }
        return Self()
    }

    func save(_ source: SubtitleSource?, in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.overrideKey(source) ?? Self.key)
        NotificationCenter.default.post(name: Self.changed, object: defaults)
    }
}
