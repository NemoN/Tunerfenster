import SwiftUI

enum ChannelPictureQuality: String, Hashable {
    case sd = "SD", hd = "HD", fullHD = "FHD", ultraHD = "UHD"

    struct Streams: Decodable {
        struct Track: Decodable {
            let width: Int?
            let height: Int?
        }
        let streams: [Track]

        var quality: ChannelPictureQuality? {
            let values = streams.compactMap { track -> ChannelPictureQuality? in
                guard let height = track.height, height > 0, (track.width ?? 0) > 0 else { return nil }
                if height >= 2160 { return .ultraHD }
                if height >= 1080 { return .fullHD }
                if height >= 720 { return .hd }
                return .sd
            }
            guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
            return first
        }
    }
}

extension API {
    @MainActor func pictureQuality(for service: String) async -> ChannelPictureQuality? {
        guard !connection.isRemote, qualityAccessRetry <= Date() else { return nil }
        if let request = serviceQuality[service], request.expires > Date() { return await request.task.value }
        let task = Task<ChannelPictureQuality?, Never> {
            do {
                let info: ChannelPictureQuality.Streams = try await read("service/streams", query: [.init(name: "uuid", value: service)])
                return info.quality
            } catch AppError.message("missingPermissions", _) {
                qualityAccessRetry = Date().addingTimeInterval(600)
            } catch {}
            return nil
        }
        serviceQuality[service] = (Date().addingTimeInterval(600), task)
        return await task.value
    }
}

struct ChannelQualityContent<Content: View>: View {
    let channel: Channel
    let api: API?
    let revision: Int
    @ViewBuilder let content: (ChannelPictureQuality?) -> Content
    @AppStorage("showQuality") private var showQuality = true
    private struct Request: Equatable {
        let api: ObjectIdentifier?
        let services: [String]
        let revision: Int
    }
    @State private var result: (Request, ChannelPictureQuality)?

    var body: some View {
        let request = Request(api: showQuality ? api.map(ObjectIdentifier.init) : nil, services: channel.services ?? [], revision: revision)
        content(showQuality && result?.0 == request ? result?.1 : nil)
            .task(id: request) {
                guard showQuality, let api, !api.connection.isRemote, !request.services.isEmpty else { return }
                // A channel can map to multiple services. Only label it when all agree.
                var quality: ChannelPictureQuality?
                for service in Set(request.services) {
                    guard !Task.isCancelled, let value = await api.pictureQuality(for: service),
                          quality == nil || quality == value else { return }
                    quality = value
                }
                if !Task.isCancelled, let quality { result = (request, quality) }
            }
    }
}

struct ChannelQualityBadge: View {
    let quality: ChannelPictureQuality
    var body: some View {
        Text(verbatim: quality.rawValue)
            .font(.system(size: 9, weight: .semibold)).fixedSize()
            .padding(.horizontal, 3).padding(.vertical, 1)
            .foregroundStyle(Color(nsColor: WorkspacePalette.ink))
            .background(Color(nsColor: WorkspacePalette.control), in: RoundedRectangle(cornerRadius: 3))
            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color(nsColor: WorkspacePalette.controlBorder)) }
    }
}
