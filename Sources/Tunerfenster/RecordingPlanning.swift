import Foundation

extension SavedRecording {
    var failureReason: String { recordingFailure.description(language: L10n.language) }

    // TVHeadend can prefix a reason with its own localised status. Avoid
    // appending the same error in the server language after translating it.
    var recordingFailure: AppError {
        let detail = status?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !detail.isEmpty else { return .message("failureUnknown") }
        let reason = detail.lowercased()
        let known: [(String, [String])] = [
            ("failureMissing", ["file missing", "file not found", "missing file", "datei fehlt", "datei nicht gefunden"]),
            ("failureAccess", ["access denied", "permission denied", "no access", "zugriff verweigert", "keine berechtigung"]),
            ("failureStorage", ["disk full", "disk space", "no space", "storage", "disk error", "speicherplatz", "datenträger voll"]),
            ("failureScrambled", ["descrambl", "scrambled", "verschlüsselt", "entschlüsseln"]),
            ("failureTuner", ["no free", "no adapter", "no tuner", "nofreeadapter", "adapter in use", "kein freier", "kein tuner"]),
            ("failureSignal", ["no signal", "bad signal", "badsignal", "signal quality too poor", "no input", "kein eingang", "kein signal", "signalverlust"]),
            ("failureTuning", ["tuning failed", "tuningfailed", "tuning error", "abstimmung fehlgeschlagen"]),
            ("failureData", ["data error", "datenfehler", "continuity error", "kontinuitätsfehler"]),
            ("failureMissed", ["time missed", "missed time", "verpasst"]),
            ("failureAborted", ["aborted", "interrupted", "abgebrochen", "unterbrochen"])
        ]
        if let key = known.first(where: { pair in pair.1.contains(where: reason.contains) })?.0 {
            return .message(key)
        }
        // Keep unknown server diagnostics verbatim and clearly attribute them.
        return .message("failureServer", [detail])
    }
}

extension API {
    func replaceTimer(_ old: SavedRecording, by event: Programme, reception: PlanReception) async throws {
        let jobs = try await plannedRecordings()
        guard let current = jobs.first(where: { $0.id == old.id }), current.sched_status == "scheduled",
              current.start == old.start, current.stop == old.stop, current.broadcast == old.broadcast,
              current.channel == old.channel, current.config_name == old.config_name,
              current.start_extra == old.start_extra, current.stop_extra == old.stop_extra,
              (current.start_real ?? old.start ?? 0) > Date().timeIntervalSince1970,
              let next = try await guideEvent(id: event.id, language: L10n.language),
              next.channelUuid == event.channelUuid, next.start == event.start, next.stop == event.stop,
              next.stop > next.start, next.title == event.title,
              next.startDate > Date(), !next.hasRecording, try await activeRecordings(for: next).isEmpty
        else { throw AppError.message("forecastStale") }
        let profiles = try await recordingProfiles().filter(\.usable)
        let saved = current.config_name ?? ""
        let named = profiles.filter { $0.name == saved }
        let profile = saved.isEmpty ? recordingDefaults.preferred(profiles)
            : profiles.first { $0.id == saved } ?? (named.count == 1 ? named.first : nil)
        guard let profile else { throw AppError.message("ruleProfileUnavailable") }
        func padding(_ seconds: Double?, _ fallback: Int?) -> Int? {
            guard let seconds, seconds.isFinite, (0...86400).contains(seconds) else {
                return fallback == -2 ? 0 : fallback.flatMap { $0 > 0 ? $0 : nil }
            }
            return Int(ceil(seconds / 60))
        }
        let options = RecordingOptions(profileID: profile.uuid,
            preRoll: padding(current.start_real.map { (current.start ?? $0) - $0 }, current.start_extra),
            postRoll: padding(current.stop_real.map { $0 - (current.stop ?? $0) }, current.stop_extra))
        let candidate = SavedRecording(uuid: "new", channel: next.channelUuid, start: next.start, stop: next.stop,
                                       start_extra: options.preRoll, stop_extra: options.postRoll)
        let plan = RecordingForecast(jobs.filter { $0.id != old.id } + [candidate],
                                     routes: reception.routes(), now: Date(), megabits: 0)
        guard !plan.conflicts.contains(candidate.id), !plan.unknown.contains(candidate.id) else {
            throw AppError.message("forecastStale")
        }
        // Verify the new entry on the server before retiring the old one.
        let id = try await recordProgramme(next, options: options, language: L10n.language)
        do {
            let verified = try await plannedRecordings()
            let updated = RecordingForecast(verified.filter { $0.id != old.id }, routes: reception.routes(),
                                            now: Date(), megabits: 0)
            guard id != old.id, !updated.conflicts.contains(id), !updated.unknown.contains(id),
                  verified.contains(where: {
                      $0.id == id && $0.channel == next.channelUuid && $0.broadcast == next.id &&
                      $0.start == next.start && $0.stop == next.stop && $0.sched_status == "scheduled"
                  }), let original = verified.first(where: { $0.id == old.id }),
            original.start == old.start, original.stop == old.stop, original.channel == old.channel,
            original.broadcast == old.broadcast, original.sched_status == "scheduled",
            original.config_name == current.config_name, original.start_extra == current.start_extra,
            original.stop_extra == current.stop_extra, (original.start_real ?? original.start ?? 0) > Date().timeIntervalSince1970
            else { throw AppError.message("forecastBoth") }
            try await cancelPlannedRecording(id: old.id)
        } catch { throw AppError.message("forecastBoth") }
    }
}
