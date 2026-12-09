import Foundation

struct RecordingOptions: Equatable, Sendable {
    static let paddingRange = 0...1_440

    let profileID: String
    var preRoll: Int? = nil
    var postRoll: Int? = nil

    var isValid: Bool {
        !profileID.isEmpty && [preRoll, postRoll].compactMap { $0 }.allSatisfy(Self.paddingRange.contains)
    }
}

struct ManualRecording: Sendable {
    let channel: Channel
    let start: Date?
    let duration: Int
}

extension API {
    func recordProgramme(_ event: Programme, options: RecordingOptions, language: AppLanguage) async throws -> String {
        guard options.isValid else { throw AppError.message("recordingInvalidOptions") }
        if options.preRoll == nil, options.postRoll == nil {
            return try await recordProgramme(eventID: event.id, profileID: options.profileID)
        }
        // create_by_event accepts a profile but discards padding. The DVR entry
        // endpoint applies the overrides and links the entry via broadcast.
        guard let broadcast = UInt32(exactly: event.id), broadcast > 0 else { throw AppError.message("recordingProgrammeEnded") }
        let lang = language == .german ? "ger" : "eng"
        var metadata: [String: Any] = ["broadcast": broadcast]
        if let subtitle = event.subtitle { metadata["subtitle"] = [lang: subtitle] }
        if let summary = event.summary { metadata["summary"] = [lang: summary] }
        if let description = event.description { metadata["description"] = [lang: description] }
        return try await createRecording(channelID: event.channelUuid, title: event.title ?? L10n.text("globalSearchUntitledProgramme"),
                                         start: event.start, stop: event.stop, options: options, language: language, metadata: metadata)
    }

    func recordManually(_ request: ManualRecording, options: RecordingOptions,
                        language: AppLanguage, now: Date = Date()) async throws -> String {
        guard request.duration > 0, request.start.map({ $0 > now }) ?? true else {
            throw AppError.message("recordingInvalidTime")
        }
        let start = (request.start ?? now).timeIntervalSince1970
        let title = L10n.text("manualRecordingName", arguments: [request.channel.name], language: language)
        return try await createRecording(channelID: request.channel.uuid, title: title,
                                         start: start, stop: start + TimeInterval(request.duration) * 60,
                                         options: options, language: language)
    }

    private func createRecording(channelID: String, title: String, start: TimeInterval, stop: TimeInterval,
                                 options: RecordingOptions, language: AppLanguage, metadata: [String: Any] = [:]) async throws -> String {
        guard options.isValid, !channelID.isEmpty else { throw AppError.message("recordingInvalidOptions") }
        guard let startTime = Int64(exactly: start.rounded(.down)), let stopTime = Int64(exactly: stop.rounded(.down)),
              startTime > 0, stopTime > startTime else { throw AppError.message("recordingInvalidTime") }
        var conf = metadata
        conf["channel"] = channelID
        conf["config_name"] = options.profileID
        conf["start"] = startTime
        conf["stop"] = stopTime
        conf["lang"] = language == .german ? "deu" : "eng"
        conf["disp_title"] = title
        // TVHeadend interprets 0 and -1 as inheritance. It clamps -2 to zero.
        if let preRoll = options.preRoll { conf["start_extra"] = preRoll == 0 ? -2 : preRoll }
        if let postRoll = options.postRoll { conf["stop_extra"] = postRoll == 0 ? -2 : postRoll }
        let data = try JSONSerialization.data(withJSONObject: conf)
        let response: CreatedRecording = try await post("dvr/entry/create", form: [.init(name: "conf", value: String(decoding: data, as: UTF8.self))])
        guard let uuid = response.identifier else { throw AppError.message("recordingRejected") }
        return uuid
    }
}
