import Foundation
import Darwin

// An end-to-end release check: use the shipped libVLC, demux a local clip and
// require decoded audio/video frames. It never reads server credentials or prefs.
enum PlaybackCheck {
    /// Reads the remote connection from stdin. Never put credentials or tickets in argv or output.
    @MainActor static func runAdaptive(channel: String, connection: Connection) async throws {
        guard connection.isRemote, channel.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil
        else { throw AppError.message("invalidAddressInput") }
        let api = API(connection: connection)
        defer { api.close() }
        let profiles = try await api.streamingProfiles()
        guard let profile = StreamingProfile.remoteSelection(id: nil, from: profiles)
        else { throw AppError.message("remoteProfileRequired") }
        let preview = Preview(id: 0, title: "", path: "stream/channel/" + channel, sourceState: "")
        let url = try await api.ticketURL(for: preview, selectedProfile: profile.id, preferAdaptive: true)
        guard url.lastPathComponent == "master.m3u8" else { throw AppError.message("invalidResponse") }
        let player = Playback()
        defer { player.stop() }
        player.start(url: url, key: preview.path, tvTimeshift: .client)
        var pictures: UInt32 = 0
        for second in 1...180 {
            try await Task.sleep(for: .seconds(1))
            player.updateStatus()
            if player.failed || player.ended { throw AppError.message("playbackFailed") }
            if second.isMultiple(of: 5), let stats = await player.statisticsSnapshot() {
                let input = String(format: "%.2f", stats.inputMbps)
                let footer = player.hlsInputMbps.map { String(format: "%.2f", $0) } ?? "-"
                print("\(second)s \(stats.width)x\(stats.height) hls=\(player.hlsSegmentSize ?? "-") " +
                      "bytes=\(stats.readBytes) mbps=\(input) footer=\(footer) " +
                      "displayed=\(stats.displayedPictures) lost=\(stats.lostPictures) audio=\(stats.playedAudioBuffers)")
                fflush(stdout)
                pictures = stats.displayedPictures
            }
        }
        guard pictures > 0 else { throw AppError.message("playbackFailed") }
    }

    static func run(api: VLC, file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path),
              let media = file.absoluteString.withCString({ api.mediaNew(api.instance, $0) }) else {
            throw AppError.message("vlcPlayerFailed")
        }
        defer { api.mediaRelease(media) }
        guard let player = api.playerNew(api.instance) else { throw AppError.message("vlcPlayerFailed") }
        defer { api.stop(player); api.playerRelease(player) }
        let mode = ProcessInfo.processInfo.environment["TF_CHECK_DEINTERLACE"].flatMap(PicturePreferences.Deinterlacing.init) ?? .auto
        let config = PicturePreferences(deinterlacing: mode, hardware: false)
        for option in config.options { option.withCString { api.mediaOption(media, $0) } }
        api.setMedia(player, media)
        api.applyFilter(player, mode)
        api.mute(player, 1)
        guard api.play(player) == 0 else { throw AppError.message("vlcStartFailed") }
        let deadline = Date().addingTimeInterval(15)
        repeat {
            if let stats = api.statistics(for: player, media: media) {
                if stats.decodedVideo > 0, stats.displayedPictures >= 1, stats.decodedAudio > 0, stats.readBytes > 0, stats.demuxBytes > 0 {
                    let audioTracks = api.tracks(for: player, subtitles: false)
                    _ = api.tracks(for: player, subtitles: true)
                    guard audioTracks.contains(where: { $0.id >= 0 }) else { throw AppError.message("playbackFailed") }
                    print("Format \(stats.videoMode ?? "?"), filter \(stats.filterName ?? "?")")
                    print("Playback passed: \(stats.decodedVideo) video frames, \(stats.decodedAudio) audio frames, \(stats.width)×\(stats.height), \(stats.readBytes) input bytes.")
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline && api.state(player) != 7
        throw AppError.message("playbackFailed")
    }
}
