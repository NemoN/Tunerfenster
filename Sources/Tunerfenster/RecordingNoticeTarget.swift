import CryptoKit
import Foundation

struct RecordingNoticeTarget: Codable, Equatable {
    let serverID: String
    let account: String
    let recordingID: String
    var planning: Bool? = nil

    static func account(for source: RecordingServerSource) -> String? {
        source.localScope.map { Data(SHA256.hash(data: Data($0.utf8))).base64EncodedString() }
    }

    func matches(_ source: RecordingServerSource) -> Bool {
        source.id == serverID && Self.account(for: source) == account
    }

    /// Returns false while the profile is still connecting after a cold launch.
    @MainActor func reveal(in fleet: ServerFleet) async throws -> Bool {
        guard fleet.ready else { return false }
        guard let source = fleet.recordingSources.first(where: matches),
              let node = fleet.nodes.first(where: { $0.id == serverID }),
              node.monitor.supportedViewingModes.contains(.recordings) else {
            throw AppError.message("recordingNoticeServerUnavailable")
        }
        let downloads = OfflineRecordings.shared.localRecordings(scope: source.localScope)
        let local = downloads.first { $0.0.id == recordingID && $0.1 != nil }?.0
        var item: SavedRecording?
        if let api = source.api, !api.connection.isRemote, SelectionStore.scope(for: api.connection) == source.localScope {
            do { item = try await api.recordingDetails(id: recordingID) }
            catch { if local == nil { throw error } }
            try Task.checkCancellation()
            guard fleet.recordingSources.contains(where: { matches($0) && $0.api === api }) else { return false }
        } else if local == nil { return false }

        guard let selected = item ?? local else { throw AppError.message("recordingNoticeMissing") }
        fleet.activate(serverID)
        guard fleet.activeID == serverID else { return false }
        fleet.setMode(.recordings)
        if planning == true { return true }
        let library = node.monitor.recordings
        if item == nil { library.setLocalRecordings(downloads, scope: source.localScope) }
        library.reveal(selected, fromServer: item != nil)
        return true
    }
}
