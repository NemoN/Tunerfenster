import SwiftUI

struct RecordingSpaceReport: Decodable {
    private struct Message: Decodable {
        let freediskspace: Int64?
        let totaldiskspace: Int64?
    }
    private let messages: [Message]

    var freeBytes: Int64? {
        for message in messages {
            guard let free = message.freediskspace, free >= 0 else { continue }
            if let total = message.totaldiskspace, total <= 0 || free > total { continue }
            return free
        }
        return nil
    }
}

struct RecordingDiskSpaceView: View {
    let api: API?
    var serverName: String?
    @State private var reading: (source: ObjectIdentifier, bytes: Int64?)?
    @Environment(\.locale) private var locale

    private var summary: String {
        guard let api, !api.connection.isRemote else { return L10n.text("recordingSpaceUnavailable") }
        guard let reading, reading.source == ObjectIdentifier(api) else { return L10n.text("recordingSpaceLoading") }
        guard let bytes = reading.bytes else { return L10n.text("recordingSpaceUnavailable") }
        let size = bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale))
        return L10n.text("recordingSpaceFree", size)
    }

    var body: some View {
        Label([serverName, summary].compactMap { $0 }.joined(separator: " · "), systemImage: "internaldrive")
            .font(.caption).foregroundStyle(.secondary)
            .help(L10n.text("recordingSpaceHint"))
            .accessibilityIdentifier("recordingDiskSpace")
            .task(id: api.map(ObjectIdentifier.init)) {
                guard let api, !api.connection.isRemote else { return }
                while !Task.isCancelled {
                    let bytes = await api.freeRecordingBytes()
                    guard !Task.isCancelled else { return }
                    reading = (ObjectIdentifier(api), bytes)
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
    }
}
