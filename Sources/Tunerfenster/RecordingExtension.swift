import Foundation

enum RecordingExtension: Int, CaseIterable {
    case five = 5, fifteen = 15, thirty = 30
}

extension API {
    @MainActor
    func extendRecording(uuid: String, by increment: RecordingExtension, event: Programme? = nil) async throws -> Date {
        guard !connection.isRemote, RecordingProgressOutbox.validUUID(uuid) else {
            throw AppError.message("extendRecordingUnavailable")
        }
        guard extendingRecordings.insert(uuid).inserted else { throw AppError.message("extendRecordingBusy") }
        defer { extendingRecordings.remove(uuid) }

        guard let entry = try await recordingStatus(uuid: uuid), entry.isRunning,
              event.map(entry.matches) ?? true, let stop = entry.stop, let end = entry.stop_real,
              stop > 0, end >= stop else { throw AppError.message("extendRecordingUnavailable") }

        let now = Date().timeIntervalSince1970
        // Running-status signalling can keep a recording alive beyond its scheduled end.
        let extraMinutes = Double(increment.rawValue) + max(0, ((now - end) / 60).rounded(.up))
        let expectedEnd = end + extraMinutes * 60
        var node: [String: Any] = ["uuid": uuid]
        if entry.timerec?.isEmpty != false {
            do {
                let padding = try await postRoll(of: entry, stop: stop, end: end)
                if let total = Int(exactly: Double(padding) + extraMinutes), RecordingOptions.paddingRange.contains(total) {
                    node["stop_extra"] = total
                }
            } catch {
                // A recorder account can have access to the entry but not to its profile.
                guard !Task.isCancelled, stop + extraMinutes * 60 > now else { throw error }
            }
        }
        // Time-based rules ignore padding. Moving the nominal stop also preserves
        // inherited padding when profile settings are inaccessible or padding is at its limit.
        if node["stop_extra"] == nil {
            guard let nextStop = Int64(exactly: stop + extraMinutes * 60), Double(nextStop) > now else {
                throw AppError.message("extendRecordingUnavailable")
            }
            node["stop"] = nextStop
        }

        guard let latest = try await recordingStatus(uuid: uuid), latest.isRunning, latest.matchesTiming(of: entry),
              event.map(latest.matches) ?? true else { throw AppError.message("extendRecordingUnavailable") }
        try Task.checkCancellation()
        let data = try JSONSerialization.data(withJSONObject: node)
        var writeError: Error?
        do {
            let _: RecordingExtensionResponse = try await post("idnode/save", form: [
                .init(name: "node", value: String(decoding: data, as: UTF8.self))
            ])
        } catch { writeError = error }
        // A lost response can follow a committed write. Read back once without resending the increment.
        let updated = try? await recordingStatus(uuid: uuid)
        guard let updated, updated.isRunning, updated.stop_real == expectedEnd else {
            throw writeError ?? AppError.message("extendRecordingUnconfirmed")
        }
        return Date(timeIntervalSince1970: expectedEnd)
    }

    private func postRoll(of entry: RecordingEntry, stop: Double, end: Double) async throws -> Int {
        let limit = RecordingOptions.paddingRange.upperBound
        if let value = entry.stop_extra, value != 0 && value != -1 { return min(limit, max(0, value)) }
        if stop == end { return 0 }
        // Split broadcasts can add time beyond the ordinary post-roll. Resolve the
        // inherited channel/profile padding rather than adding that segment twice.
        if entry.broadcast == 0, let minutes = Int(exactly: (end - stop) / 60), (0...limit).contains(minutes) {
            return minutes
        }
        if let channel = entry.channel, !channel.isEmpty {
            let row = try await paddingSettings(uuid: channel)
            if let value = row.channelPadding, value != 0 && value != -1 { return min(limit, max(0, value)) }
        }
        guard let profile = entry.config_name, !profile.isEmpty,
              let value = try await paddingSettings(uuid: profile).profilePadding else {
            throw AppError.message("extendRecordingUnavailable")
        }
        return min(limit, max(0, value))
    }

    private func paddingSettings(uuid: String) async throws -> RecordingPaddingSettings {
        let response: GridResponse<RecordingPaddingSettings> = try await read("idnode/load", query: [
            .init(name: "uuid", value: uuid), .init(name: "grid", value: "1")
        ])
        guard let row = response.entries.first(where: { $0.uuid == uuid }) else { throw AppError.message("extendRecordingUnavailable") }
        return row
    }
}

private extension RecordingEntry {
    func matchesTiming(of other: Self) -> Bool {
        stop == other.stop && stop_real == other.stop_real && stop_extra == other.stop_extra &&
            config_name == other.config_name && timerec == other.timerec && channel == other.channel && broadcast == other.broadcast
    }
}

private struct RecordingExtensionResponse: Decodable {}
private struct RecordingPaddingSettings: Decodable {
    let uuid: String
    let channelPadding: Int?
    let profilePadding: Int?
    enum CodingKeys: String, CodingKey {
        case uuid, channelPadding = "dvr_pst_time", profilePadding = "post-extra-time"
    }
}
