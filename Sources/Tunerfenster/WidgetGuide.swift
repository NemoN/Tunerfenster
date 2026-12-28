import Foundation

struct WidgetProgramme: Codable, Hashable {
    let title: String
    let start: Date
    let stop: Date
}

struct WidgetGuide: Codable, Equatable {
    let server: String
    let channel: String
    let name: String
    let programmes: [WidgetProgramme]
    var url: URL? { URL(string: "tunerfenster://watch/\(server)/\(channel)") }

    static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TunerfensterGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("NowNext.json")
    }

    func visible(at date: Date) -> [WidgetProgramme] {
        Array(programmes.filter { $0.stop > date }.sorted { $0.start < $1.start }.prefix(3))
    }
}
