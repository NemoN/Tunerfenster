import Foundation

/// TVHeadend describes the choices supported by this server at dvr/autorec/class.
struct AutoTimerSchema: Decodable, Sendable {
    struct Choice: Decodable, Identifiable, Sendable {
        let key: Int
        let val: String
        var id: Int { key }
    }

    struct Property: Decodable, Sendable {
        let id: String
        let choices: [Choice]
        let defaultValue: Int?
        let readOnly: Bool

        private enum CodingKeys: String, CodingKey { case id, choices = "enum", defaultValue = "default", readOnly = "rdonly" }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            defaultValue = try? values.decode(Int.self, forKey: .defaultValue)
            readOnly = try values.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
            // Some properties have a dynamic enumeration (an API descriptor).
            let items = (try? values.decode([Choice].self, forKey: .choices)) ?? []
            var seen = Set<Int>()
            choices = items.filter { seen.insert($0.key).inserted }
        }
    }

    let props: [Property]

    subscript(id: String) -> Property? { props.first { $0.id == id && !$0.readOnly } }
}
