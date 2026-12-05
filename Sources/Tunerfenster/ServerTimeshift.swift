import Foundation

struct ServerTimeshiftConfiguration: Decodable, Equatable {
    let enabled: Bool
    let onDemand: Bool?
    let durationMinutes: UInt64?
    let unlimitedDuration: Bool?
    let storageMiB: UInt64?
    let unlimitedStorage: Bool?
    let ramMiB: UInt64?
    let ramOnly: Bool?

    private enum CodingKeys: String, CodingKey { case params }

    private struct Parameter: Decodable {
        let id: String
        let flag: Bool?
        let number: UInt64?

        private enum CodingKeys: String, CodingKey { case id, value }

        init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: CodingKeys.self)
            id = try data.decode(String.self, forKey: .id)
            number = try? data.decode(UInt64.self, forKey: .value)
            flag = (try? data.decode(Bool.self, forKey: .value))
                ?? number.flatMap { $0 <= 1 ? $0 == 1 : nil }
        }
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        let params = try data.decode([Parameter].self, forKey: .params)
        let fields = Dictionary(params.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let enabled = fields["enabled"]?.flag else {
            throw DecodingError.dataCorruptedError(forKey: .params, in: data, debugDescription: "Missing Timeshift enabled flag")
        }
        self.enabled = enabled
        onDemand = fields["ondemand"]?.flag
        durationMinutes = fields["max_period"]?.number
        unlimitedDuration = fields["unlimited_period"]?.flag
        storageMiB = fields["max_size"]?.number
        unlimitedStorage = fields["unlimited_size"]?.flag
        ramMiB = fields["ram_size"]?.number
        ramOnly = fields["ram_only"]?.flag
    }
}

enum ServerTimeshiftStatus: Equatable {
    case configured(ServerTimeshiftConfiguration)
    case capability(advertised: Bool?, requiresAdmin: Bool)
}

extension API {
    func serverTimeshiftStatus() async throws -> ServerTimeshiftStatus {
        let fields = "enabled,ondemand,max_period,unlimited_period,max_size,unlimited_size,ram_size,ram_only"
        var requiresAdmin = false
        do {
            let response: GridResponse<ServerTimeshiftConfiguration> = try await read(
                "timeshift/config/load", query: [.init(name: "list", value: fields)])
            if let configuration = response.entries.first { return .configured(configuration) }
        } catch AppError.message("missingPermissions", _) {
            requiresAdmin = true
        } catch {
            try Task.checkCancellation()
        }

        // The capability is advertised while Timeshift is enabled on TVHeadend.
        // It is available to accounts that cannot read the configuration.
        try Task.checkCancellation()
        let capabilities: [String]? = try? await read("config/capabilities")
        try Task.checkCancellation()
        return .capability(advertised: capabilities?.contains("timeshift"), requiresAdmin: requiresAdmin)
    }
}
