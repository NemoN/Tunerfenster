import Foundation

enum RunningRecordingTarget: Hashable {
    case programme(Programme)
    case channel(String)
    case recording(String)

    func resolve(on api: API) async throws -> SavedRecording? {
        guard !api.connection.isRemote else { return nil }
        switch self {
        case .recording(let id):
            return try await Self.load(id, on: api)
        case .programme(let event):
            guard event.isCurrent(at: Date()) else { return nil }
            if let id = event.dvrUuid, let entry = try? await Self.load(id, on: api),
               let match = Self.match(event, in: [entry], at: Date()) { return match }
            // The EPG link can be missing or still point to an older recording.
            let entries = try await Self.runningEntries(on: api)
            return Self.match(event, in: entries, at: Date())
        case .channel(let id):
            let entries = try await Self.runningEntries(on: api)
            guard entries.contains(where: { $0.channel == id }) else { return nil }
            let schedule = try await api.programmeSchedule(channelID: id, language: L10n.language)
            let now = Date()
            guard let event = schedule.current(at: now) else { return nil }
            return Self.match(event, in: entries, at: now)
        }
    }

    private static func runningEntries(on api: API) async throws -> [SavedRecording] {
        try await api.plannedRecordings().filter {
            $0.isRunning && $0.canPlay && RecordingProgressOutbox.validUUID($0.id)
        }
    }

    private static func load(_ id: String, on api: API) async throws -> SavedRecording? {
        guard let item = try await api.recordingDetails(id: id), item.isRunning && item.canPlay else { return nil }
        return item
    }

    /// The DVR can still be writing the previous programme's padding on this channel.
    /// Use the EPG link first, then the unpadded airtime for entries without a link.
    static func match(_ event: Programme, in playableEntries: [SavedRecording], at date: Date) -> SavedRecording? {
        guard event.isCurrent(at: date) else { return nil }
        let channel = playableEntries.filter { $0.channel == event.channelUuid }
        if let linked = channel.first(where: { $0.id == event.dvrUuid && (($0.broadcast ?? 0) == 0 || $0.broadcast == event.id) }) {
            return linked
        }
        if event.id > 0, let broadcast = channel.first(where: { $0.broadcast == event.id }) { return broadcast }

        let unlinked = channel.filter { ($0.broadcast ?? 0) == 0 }
        if let exact = unlinked.first(where: { $0.start == event.start && $0.stop == event.stop }) { return exact }
        // A manual recording can start midway through the programme. Do not guess
        // between overlapping manual recordings or use a timer already in its padding.
        let now = date.timeIntervalSince1970
        let manual = unlinked.filter {
            guard let start = $0.start, let stop = $0.stop else { return false }
            return start >= event.start && start <= now && now < stop
        }
        return manual.count == 1 ? manual[0] : nil
    }
}


extension API {
    func recordingDetails(id: String) async throws -> SavedRecording? {
        guard !connection.isRemote, RecordingProgressOutbox.validUUID(id) else { return nil }
        let response: GridResponse<SavedRecording> = try await read("idnode/load", query: [
            .init(name: "uuid", value: id), .init(name: "grid", value: "1")
        ])
        return response.entries.first { $0.id == id && $0.isExisting }
    }
}
