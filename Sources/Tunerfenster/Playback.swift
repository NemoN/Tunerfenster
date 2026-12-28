import AppKit
import CVLCTeletext
import SwiftUI
import Darwin

typealias VLCRef = UnsafeMutableRawPointer

private typealias MediaOpen = @convention(c) (VLCRef?, UnsafeMutablePointer<VLCRef?>?, UnsafeMutablePointer<UInt64>?) -> Int32
private typealias MediaRead = @convention(c) (VLCRef?, UnsafeMutablePointer<UInt8>?, Int) -> Int
private typealias MediaSeek = @convention(c) (VLCRef?, UInt64) -> Int32
private typealias MediaClose = @convention(c) (VLCRef?) -> Void
private typealias MediaCallbacks = @convention(c) (VLCRef?, MediaOpen?, MediaRead?, MediaSeek?, MediaClose?, VLCRef?) -> VLCRef?

final class VLC: @unchecked Sendable {
    static let shared = Result { try VLC() }
    let library: UnsafeMutableRawPointer
    let libraryURL: URL
    let version: String
    let instance: VLCRef
    let teletextAPI: OpaquePointer?
    let mediaNew: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> VLCRef?
    private let mediaCallbacks: MediaCallbacks
    let mediaOption: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void
    let mediaRelease: @convention(c) (VLCRef?) -> Void
    let mediaStats: @convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Int32
    let playerNew: @convention(c) (VLCRef?) -> VLCRef?
    let playerRelease: @convention(c) (VLCRef?) -> Void
    let setMedia: @convention(c) (VLCRef?, VLCRef?) -> Void
    let setView: @convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Void
    let setAspect: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void
    let setDelay: @convention(c) (VLCRef?, Int64) -> Int32
    let getDelay: @convention(c) (VLCRef?) -> Int64
    let setCrop: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void
    let play: @convention(c) (VLCRef?) -> Int32
    let stop: @convention(c) (VLCRef?) -> Void
    let state: @convention(c) (VLCRef?) -> Int32
    let setVolume: @convention(c) (VLCRef?, Int32) -> Int32
    let mute: @convention(c) (VLCRef?, Int32) -> Void
    let videoSize: @convention(c) (VLCRef?, UInt32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?) -> Int32
    let getTime: @convention(c) (VLCRef?) -> Int64
    let getLength: @convention(c) (VLCRef?) -> Int64
    let getPosition: @convention(c) (VLCRef?) -> Float
    let setTime: @convention(c) (VLCRef?, Int64) -> Void
    let setPosition: @convention(c) (VLCRef?, Float) -> Void
    let setPause: @convention(c) (VLCRef?, Int32) -> Void
    let isSeekable: @convention(c) (VLCRef?) -> Int32
    let audioTracks: @convention(c) (VLCRef?) -> VLCRef?
    let subtitleTracks: @convention(c) (VLCRef?) -> VLCRef?
    let releaseTracks: @convention(c) (VLCRef?) -> Void
    let currentAudioTrack: @convention(c) (VLCRef?) -> Int32
    let currentSubtitleTrack: @convention(c) (VLCRef?) -> Int32
    let selectAudioTrack: @convention(c) (VLCRef?, Int32) -> Int32
    let selectSubtitleTrack: @convention(c) (VLCRef?, Int32) -> Int32

    private init() throws {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/VLCKit.framework/VLCKit")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AppError.message("vlcRequired")
        }
        // VLCKit includes its playback modules. Never search a separately installed
        // VLC, user plugin directory or environment override for executable code.
        unsetenv("VLC_PLUGIN_PATH")
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            throw AppError.message("vlcLoadFailed")
        }
        library = handle
        libraryURL = url
        func bind<T>(_ name: String, _: T.Type) throws -> T {
            guard let symbol = dlsym(handle, name) else { throw AppError.message("vlcUnsupported", [name]) }
            return unsafeBitCast(symbol, to: T.self)
        }
        let create = try bind("libvlc_new", (@convention(c) (Int32, UnsafePointer<UnsafePointer<CChar>?>?) -> VLCRef?).self)
        let getVersion = try bind("libvlc_get_version", (@convention(c) () -> UnsafePointer<CChar>?).self)
        version = getVersion().map { String(cString: $0) } ?? "unknown"
        mediaNew = try bind("libvlc_media_new_location", (@convention(c) (VLCRef?, UnsafePointer<CChar>?) -> VLCRef?).self)
        mediaCallbacks = try bind("libvlc_media_new_callbacks", MediaCallbacks.self)
        mediaOption = try bind("libvlc_media_add_option", (@convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void).self)
        mediaRelease = try bind("libvlc_media_release", (@convention(c) (VLCRef?) -> Void).self)
        mediaStats = try bind("libvlc_media_get_stats", (@convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Int32).self)
        playerNew = try bind("libvlc_media_player_new", (@convention(c) (VLCRef?) -> VLCRef?).self)
        playerRelease = try bind("libvlc_media_player_release", (@convention(c) (VLCRef?) -> Void).self)
        setMedia = try bind("libvlc_media_player_set_media", (@convention(c) (VLCRef?, VLCRef?) -> Void).self)
        setView = try bind("libvlc_media_player_set_nsobject", (@convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Void).self)
        setAspect = try bind("libvlc_video_set_aspect_ratio", (@convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void).self)
        setDelay = try bind("libvlc_audio_set_delay", (@convention(c) (VLCRef?, Int64) -> Int32).self)
        getDelay = try bind("libvlc_audio_get_delay", (@convention(c) (VLCRef?) -> Int64).self)
        setCrop = try bind("libvlc_video_set_crop_geometry", (@convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void).self)
        play = try bind("libvlc_media_player_play", (@convention(c) (VLCRef?) -> Int32).self)
        stop = try bind("libvlc_media_player_stop", (@convention(c) (VLCRef?) -> Void).self)
        state = try bind("libvlc_media_player_get_state", (@convention(c) (VLCRef?) -> Int32).self)
        setVolume = try bind("libvlc_audio_set_volume", (@convention(c) (VLCRef?, Int32) -> Int32).self)
        mute = try bind("libvlc_audio_set_mute", (@convention(c) (VLCRef?, Int32) -> Void).self)
        videoSize = try bind("libvlc_video_get_size", (@convention(c) (VLCRef?, UInt32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?) -> Int32).self)
        getTime = try bind("libvlc_media_player_get_time", (@convention(c) (VLCRef?) -> Int64).self)
        getLength = try bind("libvlc_media_player_get_length", (@convention(c) (VLCRef?) -> Int64).self)
        getPosition = try bind("libvlc_media_player_get_position", (@convention(c) (VLCRef?) -> Float).self)
        setTime = try bind("libvlc_media_player_set_time", (@convention(c) (VLCRef?, Int64) -> Void).self)
        setPosition = try bind("libvlc_media_player_set_position", (@convention(c) (VLCRef?, Float) -> Void).self)
        setPause = try bind("libvlc_media_player_set_pause", (@convention(c) (VLCRef?, Int32) -> Void).self)
        isSeekable = try bind("libvlc_media_player_is_seekable", (@convention(c) (VLCRef?) -> Int32).self)
        audioTracks = try bind("libvlc_audio_get_track_description", (@convention(c) (VLCRef?) -> VLCRef?).self)
        subtitleTracks = try bind("libvlc_video_get_spu_description", (@convention(c) (VLCRef?) -> VLCRef?).self)
        releaseTracks = try bind("libvlc_track_description_list_release", (@convention(c) (VLCRef?) -> Void).self)
        currentAudioTrack = try bind("libvlc_audio_get_track", (@convention(c) (VLCRef?) -> Int32).self)
        currentSubtitleTrack = try bind("libvlc_video_get_spu", (@convention(c) (VLCRef?) -> Int32).self)
        selectAudioTrack = try bind("libvlc_audio_set_track", (@convention(c) (VLCRef?, Int32) -> Int32).self)
        selectSubtitleTrack = try bind("libvlc_video_set_spu", (@convention(c) (VLCRef?, Int32) -> Int32).self)
        var arguments = ["--quiet", "--no-interact", "--keystore=memory", "--no-video-title-show", "--no-video-on-top", "--no-osd", "--avcodec-hw=videotoolbox", "--no-media-library", "--no-sub-autodetect-file"]
        // A live playlist has a short window. Select the rendition by measured throughput
        // before a slow connection falls behind the oldest available segment.
        arguments.append("--adaptive-logic=rate")
        // VLCKit also auto-saves when a player stops. The read-only config
        // target makes that path return before taking a nested config lock.
        arguments += ["--ignore-config", "--config=/dev/fd"]
        #if arch(arm64)
        // VLCKit 3.7.4 bundles an mpg123 ARM CPU probe that is unsafe across
        // simultaneous decoder starts. Prefer FFmpeg for MPEG audio while
        // keeping hardware video decoding and native DVB subtitles first.
        arguments.append("--codec=ffmpeghw,videotoolbox,dvbsub,ffmpeg,any")
        #endif
        if ProcessInfo.processInfo.arguments.contains("--check-playback") || ProcessInfo.processInfo.arguments.contains("--check-remote-hls") {
            arguments += ["--vout=dummy", "--aout=dummy", "--avcodec-hw=none"]
        }
        let strings = arguments.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let pointers = strings.map { $0.map { UnsafePointer<CChar>($0) } }
        guard let result = pointers.withUnsafeBufferPointer({ create(Int32(arguments.count), $0.baseAddress) }) else {
            throw AppError.message("vlcStartFailed")
        }
        instance = result
        teletextAPI = tf_teletext_load(handle)
    }

    deinit { tf_teletext_release(teletextAPI) }

    func media(for reader: any LiveInputReader) -> VLCRef? {
        mediaCallbacks(instance, nil, { context, bytes, count in
            guard let context, let bytes else { return -1 }
            let reader = Unmanaged<AnyObject>.fromOpaque(context).takeUnretainedValue() as! any LiveInputReader
            return reader.read(into: bytes, count: count)
        }, nil, nil, Unmanaged.passUnretained(reader as AnyObject).toOpaque())
    }

    func tracks(for player: VLCRef, subtitles: Bool) -> [PlaybackTrack] {
        guard let first = subtitles ? subtitleTracks(player) : audioTracks(player) else { return [] }
        defer { releaseTracks(first) }
        var result = [PlaybackTrack]()
        var node: VLCRef? = first
        // libvlc_track_description_t: int, char pointer, next pointer.
        while let current = node, result.count < 256 {
            let id = current.load(as: Int32.self)
            let name = current.load(fromByteOffset: 8, as: UnsafePointer<CChar>?.self)
            if let name { result.append(PlaybackTrack(id: id, name: String(cString: name))) }
            node = current.load(fromByteOffset: 16, as: VLCRef?.self)
        }
        return result
    }

    func applyFilter(_ player: VLCRef, _ filter: PicturePreferences.Deinterlacing) {
        tf_deinterlace(teletextAPI, player, filter.state, filter.mode)
    }

    func updateVideoCrop(for player: VLCRef, subtitle: Int32? = nil, crop: PicturePreferences.Ratio = .original) {
        // VLC's cropped video output can corrupt bitmap subtitle rendering.
        // Retain the top-line crop when subtitles are disabled.
        if (subtitle ?? currentSubtitleTrack(player)) >= 0 {
            setCrop(player, nil)
        } else {
            (crop == .original ? "0+1+0+0" : crop.rawValue).withCString { setCrop(player, $0) }
        }
    }

    func statistics(for player: VLCRef, media: VLCRef, includeVideoSize: Bool = true) -> StreamStatistics? {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: StreamStatistics.byteCount, alignment: 4)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: StreamStatistics.byteCount)
        guard mediaStats(media, buffer) != 0 else { return nil }
        var width: UInt32 = 0, height: UInt32 = 0
        if includeVideoSize { _ = videoSize(player, 0, &width, &height) }
        var result = StreamStatistics(buffer: UnsafeRawBufferPointer(start: buffer, count: StreamStatistics.byteCount),
                                width: width, height: height)
        if includeVideoSize && height > 0 {
            let video = tf_video_info(teletextAPI, player, media)
            result.scan = video.scan
            result.fps = video.fps
            result.filter = video.filter
        }
        return result
    }

}

private final class PlayerHandle: @unchecked Sendable {
    let api: VLC
    let pointer: VLCRef
    let canvas: VideoCanvas
    let queue = DispatchQueue(label: "de.local.Tunerfenster.player", qos: .userInitiated)
    let teletext: TeletextDecoder
    // Keep the media_new reference until the player has stopped using it.
    // Sampling must not retain/release it while VLC's input thread can
    // change the same non-atomic libVLC 3 media reference count.
    private var media: VLCRef?
    private var reader: (any LiveInputReader)?
    private var gatewayVideo: GatewayVideoOutput?

    init(api: VLC, pointer: VLCRef, canvas: VideoCanvas) {
        self.api = api; self.pointer = pointer; self.canvas = canvas
        teletext = TeletextDecoder(queue: queue, readSubtitle: {
                .init(track: api.currentSubtitleTrack(pointer), page: tf_teletext_requested_page(api.teletextAPI, pointer))
            },
            select: { tf_teletext_select(api.teletextAPI, pointer, $0) },
            applyOpacity: { tf_teletext_set_opaque(api.teletextAPI, pointer, $0) },
            clearCrop: { api.setCrop(pointer, nil) },
            restoreSubtitle: { selection in
                tf_teletext_restore_page(api.teletextAPI, pointer, selection.page)
                let restored = api.selectSubtitleTrack(pointer, selection.track) == 0 ? selection.track : -1
                api.updateVideoCrop(for: pointer, subtitle: restored)
            })
    }

    var picture = PicturePreferences()

    func applyPicture(_ value: PicturePreferences) {
        dispatchPrecondition(condition: .onQueue(queue))
        picture = value
        api.applyFilter(pointer, value.deinterlacing)
        value.aspect.rawValue.withCString { api.setAspect(pointer, $0) }
        refreshPicture()
    }

    func refreshPicture() {
        api.updateVideoCrop(for: pointer, crop: picture.crop)
        if api.getDelay(pointer) != picture.delayUS { _ = api.setDelay(pointer, picture.delayUS) }
    }

    func stopMedia() {
        dispatchPrecondition(condition: .onQueue(queue))
        api.stop(pointer)
        configureVideo(nil)
        api.setMedia(pointer, nil)
        if let media { api.mediaRelease(media) }
        media = nil; reader = nil
    }

    func configureVideo(_ output: GatewayVideoOutput?) {
        dispatchPrecondition(condition: .onQueue(queue))
        if let output, output.install(api: api, player: pointer) {
            gatewayVideo = output
        } else if gatewayVideo != nil {
            api.setView(pointer, Unmanaged.passUnretained(canvas).toOpaque())
            gatewayVideo = nil
        }
    }

    func displayAspect() -> Double {
        dispatchPrecondition(condition: .onQueue(queue))
        if picture.crop != .original && api.currentSubtitleTrack(pointer) < 0, let ratio = picture.crop.value { return ratio }
        if let ratio = picture.aspect.value { return ratio }
        return tf_display_aspect(api.teletextAPI, media)
    }

    func trackInfo() -> (audio: [PlaybackTrack], subtitles: [PlaybackTrack], hasTeletext: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        typealias Tracks = (audio: [PlaybackTrack], subtitles: [PlaybackTrack])
        var tracks: Tracks = (api.tracks(for: pointer, subtitles: false), api.tracks(for: pointer, subtitles: true))
        let hasTeletext = withUnsafeMutablePointer(to: &tracks) { buffer in
            tf_track_metadata(api.teletextAPI, media, { context, id, language, audio, teletext in
                guard let context else { return }
                let tracks = context.assumingMemoryBound(to: Tracks.self)
                if audio {
                    if let index = tracks.pointee.audio.firstIndex(where: { $0.id == id }) {
                        tracks.pointee.audio[index].language = language.map { String(cString: $0) }
                    }
                } else if let index = tracks.pointee.subtitles.firstIndex(where: { $0.id == id }) {
                    tracks.pointee.subtitles[index].language = language.map { String(cString: $0) }
                    tracks.pointee.subtitles[index].isTeletext = teletext
                }
            }, buffer)
        }
        return (tracks.audio, tracks.subtitles, hasTeletext)
    }

    func installMedia(_ newMedia: VLCRef, reader: (any LiveInputReader)?) {
        dispatchPrecondition(condition: .onQueue(queue))
        api.setMedia(pointer, newMedia)
        if let media { api.mediaRelease(media) }
        media = newMedia
        self.reader = reader
    }

    func statistics(includeVideoSize: Bool = true) -> StreamStatistics? {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let media else { return nil }
        return api.statistics(for: pointer, media: media, includeVideoSize: includeVideoSize)
    }

    deinit {
        let api = api, pointer = pointer, canvas = canvas, media = media, reader = reader, output = gatewayVideo
        reader?.cancel()
        // VLC's stop can wait for its main-thread video teardown. Never block AppKit.
        queue.async {
            api.stop(pointer)
            api.setView(pointer, nil)
            api.playerRelease(pointer)
            if let media { api.mediaRelease(media) }
            withExtendedLifetime((reader, output)) {}
            DispatchQueue.main.async { withExtendedLifetime(canvas) {} }
        }
    }
}

final class VideoCanvas: NSView {
    private var gatewayPicture: CALayer?

    func present(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if gatewayPicture == nil {
            wantsLayer = true
            let picture = CALayer()
            picture.frame = bounds
            picture.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            picture.contentsGravity = .resizeAspect
            layer?.addSublayer(picture)
            gatewayPicture = picture
        }
        gatewayPicture?.contents = image
        CATransaction.commit()
    }

    func clearGatewayPicture() {
        gatewayPicture?.removeFromSuperlayer()
        gatewayPicture = nil
    }

    private struct Workspace {
        weak var host: VideoHost?
    }
    private var workspaces = [Workspace]()
    private var workspaceHost: VideoHost? { workspaces.last?.host }
    private weak var miniPlayerHost: NSView?
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { NSColor.black.setFill(); dirtyRect.fill() }

    func workspaceDidMoveToWindow(_ host: VideoHost) {
        // SwiftUI can briefly mount two surfaces or create a preview that
        // never reaches a window. Only mounted hosts may take the live video.
        workspaces.removeAll { $0.host == nil || $0.host === host }
        if host.window != nil { workspaces.append(Workspace(host: host)) }
        if miniPlayerHost == nil, let workspaceHost, superview !== workspaceHost {
            move(to: workspaceHost)
        }
    }

    func showInMiniPlayer(_ host: NSView) {
        miniPlayerHost = host
        move(to: host)
    }

    func leaveMiniPlayer(_ host: NSView) {
        guard miniPlayerHost === host else { return }
        miniPlayerHost = nil
        if let workspaceHost { move(to: workspaceHost) } else { removeFromSuperview() }
    }

    private func move(to host: NSView) {
        host.addSubview(self)
        autoresizingMask = [.width, .height]
        frame = host.bounds
    }
}

struct PlaybackTrack: Equatable, Identifiable, Sendable {
    let id: Int32
    let name: String
    var language: String? = nil
    var isTeletext = false
}

@MainActor
final class Playback: ObservableObject, LiveTeletextTarget {
    let canvas = VideoCanvas(frame: .zero)
    @Published private var statusMessage: AppError = .message("playbackConnecting")
    @Published private var tuningFailure: TuningFailure?
    var status: String { tuningFailure.map { L10n.text($0.rawValue) } ?? statusMessage.localizedDescription }
    @Published var isPlaying = false
    @Published private(set) var hasVideo = false
    @Published private(set) var streamRevision = UUID()
    @Published private(set) var isPaused = false
    @Published private(set) var ended = false
    @Published private(set) var failed = false
    @Published private(set) var positionSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published private(set) var canSeek = false
    @Published private(set) var timelineEstimated = false
    @Published private(set) var restoringPosition = false
    @Published private(set) var resumeFailed = false
    @Published private(set) var audioTracks = [PlaybackTrack]()
    @Published private(set) var subtitleTracks = [PlaybackTrack]()
    @Published private(set) var selectedAudioTrack: Int32 = -1
    @Published private(set) var selectedSubtitleTrack: Int32 = -1
    @Published private(set) var defaultAudioTrack: Int32?
    @Published private(set) var hasTeletext = false
    @Published private(set) var teletext: TeletextNavigation?
    var usesAlternateAudioTrack: Bool {
        guard let defaultAudioTrack else { return false }
        return selectedAudioTrack != defaultAudioTrack
    }
    private var adaptiveMaster: URL?
    private var gateway: GatewayHLS?
    private var segmentTask: Task<Void, Never>?
    private var hlsTransfer: GatewayHLS.Transfer?
    var hlsInputMbps: Double? { hlsTransfer?.megabits(at: ProcessInfo.processInfo.systemUptime) }
    private var qualityPoll: Task<Void, Never>?
    @Published private(set) var hlsSegmentSize: String?

    private func observeHLSQuality(_ master: URL) {
        guard var parts = URLComponents(url: master, resolvingAgainstBaseURL: false),
              parts.queryItems?.contains(where: { $0.name == "quality" }) == true else { return }
        parts.path = master.deletingLastPathComponent().appendingPathComponent("quality").path
        guard let url = parts.url else { return }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        qualityPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, self?.adaptiveMaster == master else { return }
                guard let (data, reply) = try? await URLSession.shared.data(for: request),
                      !Task.isCancelled, self?.adaptiveMaster == master else { continue }
                if let response = reply as? HTTPURLResponse, response.statusCode == 200,
                   let size = String(data: data, encoding: .ascii),
                   size.range(of: #"^[1-9][0-9]{0,4}x[1-9][0-9]{0,4}$"#, options: .regularExpression) != nil {
                    self?.hlsSegmentSize = size.replacingOccurrences(of: "x", with: " × ")
                }
            }
        }
    }

    private func closeAdaptiveStream() {
        guard let master = adaptiveMaster else { return }
        canvas.clearGatewayPicture()
        segmentTask?.cancel()
        segmentTask = nil
        gateway?.cancel()
        gateway = nil
        hlsTransfer = nil
        qualityPoll?.cancel()
        qualityPoll = nil
        hlsSegmentSize = nil
        adaptiveMaster = nil
        var request = URLRequest(url: master, timeoutInterval: 4)
        request.httpMethod = "DELETE"
        URLSession.shared.dataTask(with: request).resume()
    }

    private var timeshiftStream: TimeshiftStream?
    private var timeshiftReader: (any LiveInputReader)?
    private var serverTimeshift: HTSPTimeshift?
    private var localBuffer: TimeshiftBuffer?
    private var liveOnly = false
    private var streamTimeshiftMode: TimeshiftMode?
    var hasTimeshiftSession: Bool { streamTimeshiftMode.map { $0 != .off } == true }
    var canStartTimeshift: Bool { !hasTimeshiftSession && tvTimeshiftMode.map { $0 != .off } == true && isPlaying }
    var timeshiftUnavailableMessage: String? {
        guard let mode = tvTimeshiftMode, mode != .off, liveOnly || localBuffer?.isTransportStream == false else { return nil }
        return mode == .server ? "timeshiftServerUnavailable" : "streamProfileLiveOnly"
    }
    var timeshiftSourceHelp: String {
        if let message = timeshiftUnavailableMessage { return L10n.text(message) }
        if usesServerTimeshift { return L10n.text("timeshiftServer") }
        if localBuffer != nil { return L10n.text("timeshiftLocal") }
        return L10n.text("timeshift")
    }
    private var serverStarted: TimeInterval?
    private var serverClock: ServerBufferClock?
    @Published private(set) var seekingTimeshift = false
    private var seekRequest: (id: UUID, target: TimeInterval, paused: Bool)?
    private var queuedTimeshiftTarget: TimeInterval?
    private var togglePauseAfterSeek = false
    private var pauseAfterSeek: Task<Void, Never>?
    private var serverDelay: TimeInterval = 0
    var usesServerTimeshift: Bool { serverStarted != nil }
    func bufferedProgramme(from start: Double, until stop: Double) -> TimeshiftReader? {
        localBuffer?.exportReader(from: start, until: stop)
    }

    var localTimeshiftUsage: TimeshiftBuffer.Usage? { localBuffer?.usage }
    // The active stream keeps its buffer when the workspace changes. Only TV records channel history.
    private var tvTimeshiftMode: TimeshiftMode?
    private var serverControls: HTSPTimeshift? { usesServerTimeshift ? serverTimeshift : nil }
    @Published private(set) var timeshiftPausedAt: TimeInterval?
    @Published private(set) var watchingLive = true
    private var replayOrigin: TimeInterval = 0
    private var playingMediaRevision: UUID?

    var timeshiftRange: ClosedRange<TimeInterval>? {
        if let serverStarted { return serverClock?.range(since: serverStarted) }
        guard localBuffer?.isTransportStream == true else { return nil }
        return localBuffer?.range
    }
    var canPauseTimeshift: Bool { usesServerTimeshift || timeshiftRange != nil }
    func timeshiftPreview(range: ClosedRange<TimeInterval>, epoch: TimeInterval) -> RecordingPreviewSource {
        let revision = streamRevision
        let start = Date(timeIntervalSince1970: epoch + range.lowerBound)
        let end = Date(timeIntervalSince1970: epoch + (timeshiftRange?.upperBound ?? range.upperBound))
        return RecordingPreviewSource(id: revision, timeshiftStart: start, timeshiftEnd: end) { [weak self] in
            // Freeze the drag's origin even as new data advances the window.
            return { [weak self] offset, _ in
                let target = range.lowerBound + offset
                guard let self, self.streamRevision == revision, self.timeshiftRange?.contains(target) == true else { return nil }
                let reader = self.usesServerTimeshift
                    ? self.serverTimeshift?.previews.reader(at: target)
                    : self.localBuffer?.previewReader(at: target)
                guard let reader else { return nil }
                let image = await VLCPreviewDecoder(timeshift: reader).firstFrame()
                guard !Task.isCancelled, self.streamRevision == revision,
                      self.timeshiftRange?.contains(target) == true else { return nil }
                return image
            }
        }
    }
    var timeshiftPosition: TimeInterval? {
        guard let range = timeshiftRange, let handle else { return nil }
        if let timeshiftPausedAt { return max(range.lowerBound, timeshiftPausedAt) }
        if watchingLive { return range.upperBound }
        if usesServerTimeshift { return max(range.lowerBound, range.upperBound - serverDelay) }
        // The outgoing VLC clock can still be visible while the replacement reader opens.
        let seconds = playingMediaRevision == streamRevision ? max(0, Double(handle.api.getTime(handle.pointer)) / 1000) : 0
        return min(range.upperBound, max(range.lowerBound, replayOrigin + seconds))
    }

    deinit {
        if let pictureObserver { NotificationCenter.default.removeObserver(pictureObserver) }
        trackPolling?.cancel()
        segmentTask?.cancel()
        gateway?.cancel()
        qualityPoll?.cancel()
        timeshiftReader?.cancel()
        serverTimeshift?.stop()
        timeshiftStream?.stop()
    }

    private var pictureObserver: NSObjectProtocol?
    @Published private(set) var picture = PicturePreferences()
    var canSavePicture: Bool { PicturePreferences.overrideKey(subtitleSource) != nil }
    var hasPictureOverride: Bool {
        guard let key = PicturePreferences.overrideKey(subtitleSource) else { return false }
        return preferences.data(forKey: key) != nil
    }

    func savePicture(_ value: PicturePreferences, individual: Bool) {
        value.save(individual ? subtitleSource : nil, in: preferences)
        reloadPicture()
    }

    func clearPictureOverride() {
        guard let key = PicturePreferences.overrideKey(subtitleSource) else { return }
        preferences.removeObject(forKey: key)
        reloadPicture()
        NotificationCenter.default.post(name: PicturePreferences.changed, object: preferences)
    }

    private func reloadPicture() {
        let value = PicturePreferences.read(subtitleSource, in: preferences)
        guard value != picture else { return }
        picture = value
        if let handle, current != nil { handle.queue.async { handle.applyPicture(value) } }
    }

    private var trackScope: String?
    private var hadAudioPreference = false
    private var subtitleSource: SubtitleSource?
    private var hadSubtitlePreference = false
    private var trackPolling: Task<Void, Never>?
    var pollsTracks: Bool { trackPolling != nil }
    private var resumeTarget: Double?
    private var resumeRequested: Date?
    private var handle: PlayerHandle?
    var beganWatching: ((String) -> Void)?
    private var watchConfirmation: Task<Void, Never>?
    private var current: String?
    // Audio-only channels and recordings can also receive transport commands.
    var isRenderingMedia: Bool {
        guard current != nil, let handle else { return false }
        return handle.api.state(handle.pointer) == 3
    }
    private var isNetworkStream = false
    private var networkSamplePending = false
    private var networkSample: (revision: UUID, counter: StreamThroughputSampler.Counter)?
    private var lastStart = Date.distantPast
    let metrics = PlaybackMetrics()
    private var switchStarted: TimeInterval?
    private var reconnectTime: TimeInterval?
    private var reconnectRing: TimeshiftBuffer?

    func markSwitch() {
        switchStarted = ProcessInfo.processInfo.systemUptime
        metrics.switchMS = nil
    }

    private func rememberBuffer() {
        if let ring = localBuffer, ring.isTransportStream == true { reconnectRing = ring }
        if !watchingLive, let position = timeshiftPosition { reconnectTime = position }
    }

    private func resumeReader(_ buffer: TimeshiftBuffer) -> TimeshiftReader {
        defer { reconnectRing = nil; reconnectTime = nil }
        if let target = reconnectTime, buffer.range?.contains(target) == true {
            let reader = buffer.reader(at: target, paced: true)
            watchingLive = false
            replayOrigin = reader.time ?? target
            return reader
        }
        return buffer.reader()
    }
    private var volume: Int32?
    private var muted = true
    private var health = PlaybackHealth()
    private var pendingRecovery = false
    @Published private(set) var recoveryCount = 0
    @Published private(set) var lastRecovery: PlaybackHealth.Failure?

    private func checkLiveOutput() async {
        guard decoderIsPlaying, !isPaused, timeshiftPausedAt == nil, !seekingTimeshift,
              !pendingRecovery, let stats = await statisticsSnapshot(),
              !isPaused, timeshiftPausedAt == nil, !seekingTimeshift else {
            health.suspend()
            return
        }
        metrics.observe(stats, revision: streamRevision, recoveries: recoveryCount)
        let audible = !muted && selectedAudioTrack >= 0 && volume != 0
        guard let failure = health.observe(video: stats.width > 0 || stats.decodedVideo > 0 ? stats.displayedPictures : nil,
                                           audio: audible ? stats.playedAudioBuffers : nil,
                                           now: ProcessInfo.processInfo.systemUptime) else { return }
        recoveryCount += 1
        lastRecovery = failure
        // Restart the reader first if the buffered position can be retained.
        if !watchingLive, let time = timeshiftPosition, timeshiftRange?.contains(time) == true,
           recoveryCount == 1 {
            seekTimeshift(to: time)
        } else {
            pendingRecovery = true
            statusMessage = .message("playbackReconnecting")
        }
    }

    private var bufferingWatch = PlaybackBufferingWatch()
    private var retryDelay: TimeInterval = 6
    private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        pictureObserver = NotificationCenter.default.addObserver(forName: PicturePreferences.changed, object: preferences, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reloadPicture() }
        }
        do {
            let api = try VLC.shared.get()
            guard let pointer = api.playerNew(api.instance) else { throw AppError.message("vlcPlayerFailed") }
            handle = PlayerHandle(api: api, pointer: pointer, canvas: canvas)
            api.setView(pointer, Unmanaged.passUnretained(canvas).toOpaque())
            "0+1+0+0".withCString { api.setCrop(pointer, $0) }
        } catch { statusMessage = .wrapping(error) }
    }

    func needsStart(key: String, mode: TimeshiftMode?) -> Bool {
        guard let handle else { return false }
        if current != key || tvTimeshiftMode != mode { return true }
        if pendingRecovery && !seekingTimeshift && timeshiftPausedAt == nil { return true }
        if gateway != nil, hlsSegmentSize == nil, Date().timeIntervalSince(lastStart) < 20 { return false }
        if seekingTimeshift || timeshiftPausedAt != nil || serverTimeshift != nil && timeshiftReader == nil { return false }
        let state = handle.api.state(handle.pointer)
        let stalled = bufferingWatch.observe(state: state, now: ProcessInfo.processInfo.systemUptime)
        return (stalled || [0, 5, 6, 7].contains(state)) && Date().timeIntervalSince(lastStart) > retryDelay
    }

    func start(url: URL, key: String, resumeAt: Double = 0, tvTimeshift: TimeshiftMode? = nil,
               server: HTSPChannel? = nil, subtitlesFor source: SubtitleSource? = nil, ticket: (@MainActor () async throws -> URL)? = nil) {
        guard let handle else { return }
        guard needsStart(key: key, mode: tvTimeshift) else { updateStatus(); return }
        let changed = current != key || tvTimeshift != tvTimeshiftMode
        let recovering = pendingRecovery
        if changed {
            reconnectRing = nil
            reconnectTime = nil
            metrics.reset()
            markSwitch()
            tuningFailure = nil
            health = PlaybackHealth()
            recoveryCount = 0
            lastRecovery = nil
        } else if !recovering && tvTimeshift != nil {
            recoveryCount += 1
            lastRecovery = .input
        }
        if !changed { rememberBuffer() }
        pendingRecovery = false
        health.suspend()
        bufferingWatch = PlaybackBufferingWatch()
        retryDelay = changed ? 6 : min(60, retryDelay * 2)
        closeAdaptiveStream()
        resetTimeshift()
        tvTimeshiftMode = tvTimeshift
        streamTimeshiftMode = tvTimeshift
        resetTeletext()
        current = key
        isNetworkStream = !url.isFileURL
        subtitleSource = source
        picture = .read(source, in: preferences)
        trackPolling?.cancel(); trackPolling = nil
        trackScope = [url.host ?? "", url.port.map(String.init) ?? "", key].joined(separator: "|")
        hadAudioPreference = false; hadSubtitlePreference = false; audioTracks = []; subtitleTracks = []
        defaultAudioTrack = nil; selectedAudioTrack = -1; selectedSubtitleTrack = -1
        streamRevision = UUID()
        lastStart = Date()
        statusMessage = .message(changed ? "playbackConnecting" : "playbackReconnecting")
        isPlaying = false; hasVideo = false
        isPaused = false; ended = false; failed = false; positionSeconds = 0; durationSeconds = 0; canSeek = false; timelineEstimated = false
        resumeTarget = resumeAt.isFinite && resumeAt > 0 ? resumeAt : nil
        resumeRequested = nil; restoringPosition = resumeTarget != nil; resumeFailed = false
        let localLimits = LocalTimeshiftLimits.load(from: preferences)
        if let server, !server.httpFallback || changed || (recovering ? recoveryCount < 2 :
            (tvTimeshift == .server || server.connection.streamingProfile != nil)) {
            let source = HTSPTimeshift(channel: server)
            let ring = reconnectRing
            serverTimeshift = source
            handle.queue.async { handle.stopMedia() }
            Task { [weak self] in
                await source.run(timeshift: tvTimeshift ?? .off, localLimits: localLimits, reusing: ring) { [weak self] event in
                    guard let self, self.serverTimeshift === source else { return }
                    switch event {
                    case .stream(let reader, let buffering, let confirmed):
                        switch buffering {
                        case .server: self.serverStarted = self.serverStarted ?? ProcessInfo.processInfo.systemUptime
                        case .local(let buffer): self.localBuffer = buffer
                        case .live: self.liveOnly = true
                        }
                        if case .local(let buffer) = buffering, buffer === self.reconnectRing {
                            self.replaceTimeshiftReader(self.resumeReader(buffer))
                        } else {
                            self.reconnectRing = nil
                            self.replaceTimeshiftReader(reader)
                        }
                        if confirmed, let request = self.seekRequest {
                            self.seekRequest = nil
                            self.finishTimeshiftSeek(at: request.target, paused: request.paused)
                        }
                    case .status(let delay, let start, let end):
                        self.serverDelay = delay
                        self.serverClock = ServerBufferClock(start: start, end: end, uptime: ProcessInfo.processInfo.systemUptime)
                        if let target = self.reconnectTime, let clock = self.serverClock {
                            self.reconnectTime = nil
                            if clock.range(since: target).contains(target) {
                                self.serverStarted = target
                                self.watchingLive = false
                                self.seekTimeshift(to: target)
                            }
                        }
                    case .seekFailed:
                        self.cancelServerSeek()
                        self.watchingLive = self.serverDelay < 1
                    case .failed(let reason):
                        self.tuningFailure = reason
                        let mode = self.tvTimeshiftMode
                        self.rememberBuffer()
                        self.resetTimeshift()
                        self.tvTimeshiftMode = mode
                        self.streamTimeshiftMode = mode
                        if server.httpFallback {
                            self.lastRecovery = .input
                            self.recoveryCount += 1
                            self.startHTTP(url: url, mode: mode, localLimits: localLimits, ticket: ticket)
                        } else {
                            self.failed = true
                            self.statusMessage = .message("streamProfileHTSPFailed")
                        }
                    }
                }
            }
        } else {
            startHTTP(url: url, mode: tvTimeshift, localLimits: localLimits, ticket: ticket)
        }
    }

    func moveLiveStream(key: String, to mode: TimeshiftMode?) {
        guard current == key, tvTimeshiftMode != mode else { return }
        tvTimeshiftMode = mode
        refreshTrackPolling()
        if mode == nil { watchConfirmation?.cancel(); watchConfirmation = nil }
        else { confirmWatching() }
    }

    func isPlayingLiveStream(key: String, mode: TimeshiftMode?) -> Bool {
        guard !pendingRecovery, current == key, tvTimeshiftMode == mode, let handle else { return false }
        return seekingTimeshift || timeshiftPausedAt != nil || [3, 4].contains(handle.api.state(handle.pointer))
    }

    func isWatching(path: String) -> Bool {
        current == path && playingMediaRevision == streamRevision && timeshiftPausedAt == nil && !seekingTimeshift && isRenderingMedia
    }

    private var decoderIsPlaying: Bool {
        guard let handle else { return false }
        return handle.api.state(handle.pointer) == 3
    }

    private func startHTTP(url: URL, mode: TimeshiftMode?, localLimits: LocalTimeshiftLimits,
                           ticket: (@MainActor () async throws -> URL)?) {
        if url.lastPathComponent == "master.m3u8", url.scheme == "https",
           url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "hls" {
            adaptiveMaster = url
            liveOnly = true
            let source = GatewayHLS(master: url)
            gateway = source
            hlsTransfer = GatewayHLS.Transfer()
            if let handle { handle.queue.async { handle.stopMedia() } }
            let revision = streamRevision
            segmentTask = Task { [weak self] in
                do {
                    try await source.run(ready: { [weak self] aspect in
                        guard let self, self.streamRevision == revision, !Task.isCancelled else { return }
                        let output = aspect.map { aspect in
                            GatewayVideoOutput(aspect: aspect) { [weak self] image in
                                guard let self, self.streamRevision == revision, self.gateway != nil else { return }
                                self.canvas.present(image)
                            }
                        }
                        self.playMedia(reader: source.input, output: output)
                    }) { [weak self] count, size in
                        guard let self, self.streamRevision == revision else { return }
                        self.hlsTransfer?.record(count, at: ProcessInfo.processInfo.systemUptime)
                        if self.hlsSegmentSize != size { self.hlsSegmentSize = size }
                    }
                } catch {
                    source.cancel()
                    guard let self, self.streamRevision == revision, !Task.isCancelled else { return }
                    self.gateway = nil
                    self.canvas.clearGatewayPicture()
                    self.hlsTransfer = nil
                    self.hlsSegmentSize = nil
                    if case GatewayHLS.Handoff.direct(let direct) = error {
                        self.playMedia(url: direct, reader: nil)
                    } else if error is URLError {
                        // Leave the failed input stopped so the monitor retries with a
                        // fresh ticket and retains segment accounting on reconnect.
                        self.failed = true
                        self.statusMessage = .wrapping(error)
                        if let handle = self.handle { handle.queue.async { handle.stopMedia() } }
                    } else {
                        self.observeHLSQuality(url)
                        self.playMedia(url: url, reader: nil)
                    }
                }
            }
            return
        }
        let bufferLocally = mode?.allowsClient == true
        liveOnly = mode == .server
        guard bufferLocally || ticket != nil else { playMedia(url: url, reader: nil); return }
        let revision = streamRevision
        Task { [weak self] in
            do {
                let authorized = try await ticket?() ?? url
                guard let self, self.streamRevision == revision else { return }
                if !bufferLocally { self.playMedia(url: authorized, reader: nil); return }
                self.timeshiftStream = TimeshiftStream(url: authorized, limits: localLimits, reusing: self.reconnectRing)
                self.localBuffer = self.timeshiftStream?.buffer
                self.liveOnly = self.localBuffer == nil
                self.timeshiftReader = self.localBuffer.map(self.resumeReader)
                self.lastStart = Date()
                self.playMedia(url: authorized, reader: self.timeshiftReader)
            } catch {
                guard let self, self.streamRevision == revision else { return }
                self.failed = true
                self.statusMessage = .wrapping(error)
            }
        }
    }

    private func playMedia(url: URL? = nil, reader: (any LiveInputReader)?, output: GatewayVideoOutput? = nil) {
        guard let handle else { return }
        let muted = muted, volume = volume, picture = picture
        let cache = PlaybackMetrics.cache(preferences)
        let revision = streamRevision
        watchConfirmation?.cancel()
        handle.queue.async { [weak self] in
            let api = handle.api, player = handle.pointer
            api.stop(player)
            handle.configureVideo(output)
            let newMedia: VLCRef?
            if let reader { newMedia = api.media(for: reader) }
            else { newMedia = url?.absoluteString.withCString { api.mediaNew(api.instance, $0) } }
            guard let media = newMedia else { return }
            let options = [":network-caching=\(cache)", ":live-caching=\(cache)", ":http-user-agent=\(AppInfo.userAgent)", ":no-video-title-show", ":no-audio-time-stretch"]
            for option in options + picture.options { option.withCString { api.mediaOption(media, $0) } }
            handle.installMedia(media, reader: reader)
            handle.applyPicture(picture)
            api.mute(player, muted ? 1 : 0)
            _ = api.play(player)
            if let volume { _ = api.setVolume(player, volume) }
            api.mute(player, muted ? 1 : 0)
            Task { @MainActor [weak self] in
                guard let self, self.streamRevision == revision else { return }
                self.playingMediaRevision = revision
                self.refreshTrackPolling()
                self.confirmWatching()
            }
        }
    }

    func confirmWatching() {
        guard tvTimeshiftMode != nil, let key = current else { return }
        let revision = streamRevision
        watchConfirmation?.cancel()
        watchConfirmation = Task { [weak self] in
            while let self, self.streamRevision == revision, !Task.isCancelled {
                if self.decoderIsPlaying, let stats = await self.statisticsSnapshot(),
                   stats.displayedPictures > 0, self.streamRevision == revision, !Task.isCancelled {
                    if let start = self.switchStarted {
                        self.metrics.switchMS = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                        self.switchStarted = nil
                    }
                    self.beganWatching?(key)
                    return
                }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
        }
    }

    private func resetTimeshift() {
        watchConfirmation?.cancel(); watchConfirmation = nil
        timeshiftReader?.cancel()
        serverTimeshift?.stop()
        timeshiftStream?.stop()
        localBuffer?.finish(); localBuffer = nil
        timeshiftStream = nil; timeshiftReader = nil; tvTimeshiftMode = nil; streamTimeshiftMode = nil
        serverTimeshift = nil; serverStarted = nil; liveOnly = false; serverDelay = 0; serverClock = nil
        seekRequest = nil; queuedTimeshiftTarget = nil; togglePauseAfterSeek = false
        seekingTimeshift = false; pauseAfterSeek?.cancel(); pauseAfterSeek = nil
        timeshiftPausedAt = nil; watchingLive = true
    }

    func toggleTimeshiftPause() {
        guard canPauseTimeshift, !seekingTimeshift, let handle else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let range = timeshiftRange ?? now...now
        if let paused = timeshiftPausedAt {
            if let serverControls { serverControls.speed(100) }
            else if paused < range.lowerBound { playTimeshift(at: range.lowerBound); return }
            timeshiftPausedAt = nil
            setPaused(false)
        } else if handle.api.state(handle.pointer) == 3 {
            let position = timeshiftPosition ?? range.upperBound
            let time = max(0, Double(handle.api.getTime(handle.pointer)) / 1000)
            let displayed = watchingLive ? max(range.lowerBound, position - 1) : position
            replayOrigin = displayed - time
            timeshiftPausedAt = displayed
            watchingLive = false
            setPaused(true)
            if let source = serverControls {
                // VLC must process pause while packets are still arriving. Waiting
                // for both sides in the opposite order stalls a custom input read.
                Task { [weak self] in
                    for _ in 0..<50 {
                        guard let self, self.serverTimeshift === source, self.timeshiftPausedAt == displayed else { return }
                        if handle.api.state(handle.pointer) == 4 { break }
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                    guard self?.serverTimeshift === source, self?.timeshiftPausedAt == displayed else { return }
                    source.speed(0)
                }
            }
        }
    }

    func seekTimeshift(to target: TimeInterval) {
        guard !seekingTimeshift, target.isFinite, let range = timeshiftRange else { return }
        let target = min(range.upperBound, max(range.lowerBound, target))
        let paused = timeshiftPausedAt != nil
        if let serverControls, let ticks = serverClock?.ticks(at: target) {
            let id = UUID()
            seekRequest = (id, target, paused)
            seekingTimeshift = true
            serverControls.seek(to: ticks)
            if paused { serverControls.speed(100) }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if self?.seekRequest?.id == id { self?.cancelServerSeek() }
            }
        } else if localBuffer != nil {
            playTimeshift(at: target)
            finishTimeshiftSeek(at: target, paused: paused)
        }
    }

    private func cancelServerSeek() {
        if seekRequest?.paused == true { serverControls?.speed(0) }
        queuedTimeshiftTarget = nil
        togglePauseAfterSeek = false
        seekRequest = nil; seekingTimeshift = false
    }

    private func finishTimeshiftSeek(at target: TimeInterval, paused: Bool) {
        watchingLive = false
        if usesServerTimeshift, let edge = timeshiftRange?.upperBound { serverDelay = max(0, edge - target) }
        guard paused else { completeTimeshiftSeek(); return }
        seekingTimeshift = true
        timeshiftPausedAt = target
        let revision = streamRevision
        pauseAfterSeek = Task { [weak self] in
            guard let self, let handle = self.handle else { return }
            for _ in 0..<120 {
                guard !Task.isCancelled, self.streamRevision == revision else { return }
                if let stats = await self.statisticsSnapshot(), stats.displayedPictures > 0 { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled, self.streamRevision == revision else { return }
            self.setPaused(true)
            for _ in 0..<50 {
                guard !Task.isCancelled, self.streamRevision == revision else { return }
                if handle.api.state(handle.pointer) == 4 { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled, self.streamRevision == revision else { return }
            self.serverControls?.speed(0)
            self.completeTimeshiftSeek()
        }
    }

    func skipTimeshift(by seconds: TimeInterval) {
        guard let range = timeshiftRange,
              let position = queuedTimeshiftTarget ?? seekRequest?.target ?? timeshiftPosition else { return }
        let target = min(range.upperBound, max(range.lowerBound, position + seconds))
        guard target != position else { return }
        if seekingTimeshift {
            queuedTimeshiftTarget = target
        } else {
            seekTimeshiftFromKeyboard(to: target)
        }
    }

    private func completeTimeshiftSeek() {
        seekingTimeshift = false
        if let target = queuedTimeshiftTarget {
            queuedTimeshiftTarget = nil
            seekTimeshiftFromKeyboard(to: target)
        }
        if !seekingTimeshift, togglePauseAfterSeek {
            togglePauseAfterSeek = false
            toggleTimeshiftPause()
        }
    }

    var timeshiftWantsPause: Bool { (timeshiftPausedAt != nil) != togglePauseAfterSeek }

    func toggleTimeshiftPauseWhenReady() {
        if seekingTimeshift { togglePauseAfterSeek.toggle() }
        else { toggleTimeshiftPause() }
    }

    private func seekTimeshiftFromKeyboard(to target: TimeInterval) {
        if let edge = timeshiftRange?.upperBound, target >= edge, timeshiftPausedAt == nil {
            returnToLive()
        } else {
            seekTimeshift(to: target)
        }
    }

    func rewindTimeshift() {
        guard !seekingTimeshift else { return }
        guard let position = timeshiftPosition else { return }
        if let serverControls {
            if timeshiftPausedAt != nil { toggleTimeshiftPause() }
            watchingLive = false
            serverControls.rewind()
        } else { playTimeshift(at: position - 30) }
    }

    func returnToLive() {
        guard !seekingTimeshift else { return }
        if let serverControls {
            if timeshiftPausedAt != nil { toggleTimeshiftPause() }
            watchingLive = true
            serverControls.live()
        } else { playTimeshift(at: nil) }
    }

    private func playTimeshift(at time: TimeInterval?) {
        guard let buffer = localBuffer, let range = buffer.range else { return }
        let reader = buffer.reader(at: time ?? range.upperBound, paced: time != nil)
        replayOrigin = reader.time ?? range.lowerBound
        timeshiftPausedAt = nil; watchingLive = time == nil
        replaceTimeshiftReader(reader)
    }

    private func replaceTimeshiftReader(_ reader: any LiveInputReader) {
        timeshiftReader?.cancel()
        resetTeletext()
        timeshiftReader = reader
        pendingRecovery = false
        health.suspend()
        hadAudioPreference = false; hadSubtitlePreference = false
        streamRevision = UUID()
        lastStart = Date()
        isPlaying = false; isPaused = false
        statusMessage = .message("playbackBuffering")
        playMedia(reader: reader)
    }

    func setVolume(_ value: Int) {
        let level = Int32(min(100, max(0, value)))
        volume = level
        guard let handle else { return }
        handle.queue.async { _ = handle.api.setVolume(handle.pointer, level) }
    }

    func setMuted(_ value: Bool) {
        muted = value
        guard let handle else { return }
        handle.queue.async { handle.api.mute(handle.pointer, value ? 1 : 0) }
    }

    func stop() {
        guard current != nil else { return }
        closeAdaptiveStream()
        resetTimeshift()
        reconnectTime = nil
        reconnectRing = nil
        switchStarted = nil
        metrics.finish()
        resetTeletext()
        current = nil
        tuningFailure = nil
        trackPolling?.cancel(); trackPolling = nil
        subtitleSource = nil
        trackScope = nil; hadAudioPreference = false; hadSubtitlePreference = false; audioTracks = []; subtitleTracks = []
        defaultAudioTrack = nil; selectedAudioTrack = -1; selectedSubtitleTrack = -1
        streamRevision = UUID()
        isPlaying = false; hasVideo = false
        isPaused = false; ended = false; failed = false; positionSeconds = 0; durationSeconds = 0; canSeek = false; timelineEstimated = false
        resumeTarget = nil; resumeRequested = nil; restoringPosition = false; resumeFailed = false
        statusMessage = .message("playbackStopped")
        guard let handle else { return }
        handle.queue.async { handle.stopMedia() }
    }

    private func refreshTrackPolling() {
        trackPolling?.cancel()
        trackPolling = nil
        let live = tvTimeshiftMode != nil
        if !live {
            guard case .recording = subtitleSource else { return }
        }
        // Keep applying preferences in full screen and the mini-player, even with no controls visible.
        trackPolling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.updateTracks(live: live)
                if live && !Task.isCancelled { await self?.checkLiveOutput() }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    func updateTracks(live: Bool = false) async {
        guard current != nil, let handle else { return }
        let revision = streamRevision
        guard playingMediaRevision == revision else { return }
        let result: ([PlaybackTrack], [PlaybackTrack], Int32, Int32, Bool) = await withCheckedContinuation { continuation in
            handle.queue.async {
                let api = handle.api, player = handle.pointer
                handle.refreshPicture()
                let info = handle.trackInfo()
                continuation.resume(returning: (info.audio, info.subtitles,
                                                api.currentAudioTrack(player), api.currentSubtitleTrack(player),
                                                live && info.hasTeletext))
            }
        }
        guard !Task.isCancelled, revision == streamRevision, current != nil else { return }
        if audioTracks != result.0 { audioTracks = result.0 }
        if subtitleTracks != result.1 { subtitleTracks = result.1 }
        if live, hasTeletext != result.4 {
            hasTeletext = result.4
            if !hasTeletext { closeTeletext() }
        }
        if defaultAudioTrack == nil {
            defaultAudioTrack = result.2 >= 0 ? result.2 : result.0.first(where: { $0.id >= 0 })?.id
        }
        if selectedAudioTrack != result.2 { selectedAudioTrack = result.2 }
        if selectedSubtitleTrack != result.3 { selectedSubtitleTrack = result.3 }
        if !audioTracks.isEmpty { applyAudioPreference() }
        if teletext == nil, !subtitleTracks.isEmpty { applySubtitlePreference() }
    }

    func toggleTeletext() {
        if teletext != nil { closeTeletext(); return }
        guard hasTeletext, let handle else { return }
        teletext = TeletextNavigation()
        handle.queue.async { handle.teletext.open() }
    }

    func closeTeletext() {
        guard teletext != nil else { return }
        teletext = nil
        if let handle { handle.queue.async { handle.teletext.close() } }
    }

    private func resetTeletext() {
        closeTeletext()
        hasTeletext = false
    }

    func teletextDigit(_ digit: UInt8) {
        if let page = teletext?.enter(digit) { navigateTeletext(page) }
    }

    func navigateTeletext(_ pageOrKey: Int32) {
        guard teletext != nil, let handle else { return }
        teletext?.clearEntry()
        handle.queue.async { handle.teletext.navigate(pageOrKey) }
    }

    func toggleTeletextBackground() {
        guard let navigation = teletext, let handle else { return }
        let opaque = !navigation.opaque
        teletext?.opaque = opaque
        handle.queue.async { handle.teletext.setOpaque(opaque) }
    }

    func chooseTrack(_ track: PlaybackTrack, subtitles: Bool) {
        guard let scope = trackScope else { return }
        var stored = preferences.dictionary(forKey: "playbackTrackPreferences") as? [String: String] ?? [:]
        let key = subtitles ? subtitleKey : scope + "|audio"
        stored[key] = track.id == -1 ? SubtitlePreference.off : track.name
        stored[key + "|id"] = String(track.id)
        if !subtitles { hadAudioPreference = true }
        preferences.set(stored, forKey: "playbackTrackPreferences")
        selectTrack(track.id, subtitles: subtitles)
    }

    private var subtitleKey: String { subtitleSource?.preferenceKey ?? (trackScope ?? "") + "|subtitle" }

    func useSubtitleSettings() {
        guard trackScope != nil else { return }
        var stored = preferences.dictionary(forKey: "playbackTrackPreferences") as? [String: String] ?? [:]
        stored[subtitleKey] = SubtitlePreference.followSettings
        stored.removeValue(forKey: subtitleKey + "|id")
        preferences.set(stored, forKey: "playbackTrackPreferences")
        hadSubtitlePreference = true
        applySubtitlePreference()
    }

    private func applySubtitlePreference() {
        guard let scope = trackScope else { return }
        var stored = preferences.dictionary(forKey: "playbackTrackPreferences") as? [String: String] ?? [:]
        let key = subtitleKey
        if stored[key] == nil, let legacy = stored[scope + "|subtitle"] {
            stored[key] = legacy
            preferences.set(stored, forKey: "playbackTrackPreferences")
        }
        let target = SubtitlePreference.target(tracks: subtitleTracks, manual: stored[key],
                                              manualID: stored[key + "|id"].flatMap(Int32.init),
                                              language: preferences.string(forKey: SubtitlePreference.languageKey) ?? "")
        let desired = target ?? (hadSubtitlePreference ? -1 : nil)
        hadSubtitlePreference = target != nil
        if let desired, desired != selectedSubtitleTrack { selectTrack(desired, subtitles: true) }
    }

    func useAudioSettings() {
        guard let scope = trackScope else { return }
        var stored = preferences.dictionary(forKey: "playbackTrackPreferences") as? [String: String] ?? [:]
        stored.removeValue(forKey: scope + "|audio")
        stored.removeValue(forKey: scope + "|audio|id")
        preferences.set(stored, forKey: "playbackTrackPreferences")
        hadAudioPreference = true
        applyAudioPreference()
    }

    private func applyAudioPreference() {
        guard let scope = trackScope else { return }
        let stored = preferences.dictionary(forKey: "playbackTrackPreferences") as? [String: String]
        let target = AudioPreference.target(tracks: audioTracks, manual: stored?[scope + "|audio"],
                                            manualID: stored?[scope + "|audio|id"].flatMap(Int32.init),
                                            language: preferences.string(forKey: AudioPreference.languageKey) ?? "")
        let desired = target ?? (hadAudioPreference ? defaultAudioTrack : nil)
        hadAudioPreference = target != nil
        if let desired, desired != selectedAudioTrack { selectTrack(desired, subtitles: false) }
    }

    private func selectTrack(_ id: Int32, subtitles: Bool) {
        guard let handle else { return }
        if subtitles { selectedSubtitleTrack = id } else { selectedAudioTrack = id }
        handle.queue.async {
            if subtitles {
                if handle.api.selectSubtitleTrack(handle.pointer, id) == 0 {
                    handle.api.updateVideoCrop(for: handle.pointer, subtitle: id, crop: handle.picture.crop)
                }
            } else { _ = handle.api.selectAudioTrack(handle.pointer, id) }
        }
    }

    func fitVideoWindow() async {
        guard let handle, let window = canvas.window, !window.styleMask.contains(.fullScreen),
              !(window is MiniPlayerPanel), let screen = window.screen else { return }
        let revision = streamRevision
        let ratio: Double = await withCheckedContinuation { result in
            handle.queue.async { result.resume(returning: handle.displayAspect()) }
        }
        guard streamRevision == revision, canvas.window === window, ratio > 0 else { return }
        let frame = VideoWindowLayout.fit(frame: window.frame, video: canvas.bounds.size, ratio: ratio,
                                          screen: screen.visibleFrame, minimum: window.minSize)
        window.setFrame(frame, display: true, animate: true)
    }

    func statisticsSnapshot() async -> StreamStatistics? {
        guard current != nil, let handle, !Task.isCancelled else { return nil }
        let revision = streamRevision
        var result: StreamStatistics? = await withCheckedContinuation { continuation in
            handle.queue.async {
                continuation.resume(returning: handle.statistics())
            }
        }
        guard !Task.isCancelled, revision == streamRevision, current != nil else { return nil }
        if let hlsTransfer, let rate = hlsInputMbps {
            result?.readBytes = hlsTransfer.bytes
            result?.inputMbps = rate
        }
        return result
    }

    func sampleNetworkThroughput() -> (revision: UUID, counter: StreamThroughputSampler.Counter)? {
        guard current != nil, isNetworkStream, let handle else { return nil }
        let revision = streamRevision
        if let buffer = localBuffer {
            return (revision, .init(bytes: buffer.receivedBytes, time: ProcessInfo.processInfo.systemUptime))
        }
        // A VLC operation can stall this queue. Keep at most one sample queued per player.
        if !networkSamplePending {
            networkSamplePending = true
            handle.queue.async { [weak self] in
                let stats = handle.statistics(includeVideoSize: false)
                let sample = stats.map {
                    StreamThroughputSampler.Counter(bytes: UInt32(truncatingIfNeeded: $0.readBytes), time: ProcessInfo.processInfo.systemUptime)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.networkSamplePending = false
                    guard self.streamRevision == revision else { return }
                    self.networkSample = sample.map { (revision, $0) }
                }
            }
        }
        guard networkSample?.revision == revision else { return nil }
        return networkSample
    }

    func togglePaused() {
        setPaused(!isPaused)
    }

    func setPaused(_ value: Bool) {
        guard current != nil, let handle else { return }
        isPaused = value
        handle.queue.async { handle.api.setPause(handle.pointer, value ? 1 : 0) }
    }

    func seek(to seconds: Double, manually: Bool = true) {
        guard current != nil, canSeek, seconds.isFinite, let handle else { return }
        if manually { resumeTarget = nil; resumeRequested = nil; restoringPosition = false; resumeFailed = false }
        let value = max(0, min(durationSeconds, seconds))
        positionSeconds = value
        let fraction = Float(value / durationSeconds), estimated = timelineEstimated
        handle.queue.async {
            if estimated { handle.api.setPosition(handle.pointer, fraction) }
            else { handle.api.setTime(handle.pointer, Int64(value * 1000)) }
        }
    }

    func updateTimeline(fallbackDuration: Double = 0) async {
        guard current != nil, let handle else { return }
        let revision = streamRevision
        let values: (Int64, Int64, Bool, Float, Int32) = await withCheckedContinuation { continuation in
            handle.queue.async {
                continuation.resume(returning: (handle.api.getTime(handle.pointer), handle.api.getLength(handle.pointer),
                                                handle.api.isSeekable(handle.pointer) != 0, handle.api.getPosition(handle.pointer), handle.api.state(handle.pointer)))
            }
        }
        guard !Task.isCancelled, revision == streamRevision, current != nil else { return }
        let previousPosition = positionSeconds
        timelineEstimated = values.1 <= 0 && fallbackDuration > 0
        durationSeconds = values.1 > 0 ? Double(values.1) / 1000 : max(0, fallbackDuration)
        positionSeconds = max(0, Double(values.0) / 1000)
        // MPEG-TS may have no VLC duration and its clock can restart after a
        // byte-position seek. Use the file position with TVHeadend's estimate.
        if timelineEstimated, values.3.isFinite, values.3 > 0, values.3 <= 1 {
            positionSeconds = Double(values.3) * durationSeconds
        }
        // VLC may clear its clock on EOF or failure. Keep the last observed position so
        // an interrupted connection cannot erase the user's resume point.
        if [6, 7].contains(values.4), positionSeconds < 1, previousPosition >= 1 { positionSeconds = previousPosition }
        canSeek = values.2 && durationSeconds > 0
        updateStatus()
        if let target = resumeTarget {
            if resumeRequested == nil, canSeek, isPlaying || isPaused {
                if target >= durationSeconds {
                    resumeTarget = nil; restoringPosition = false
                } else {
                    seek(to: target, manually: false)
                    resumeRequested = Date()
                }
            } else if resumeRequested != nil, positionSeconds > 0,
                      abs(positionSeconds - target) < max(2, min(5, target * 0.1)), isPlaying || isPaused {
                resumeTarget = nil; resumeRequested = nil; restoringPosition = false
            }
            if restoringPosition, Date().timeIntervalSince(resumeRequested ?? lastStart) > 12 {
                resumeTarget = nil; resumeRequested = nil; restoringPosition = false; resumeFailed = true
            }
        }
    }

    func updateStatus(reportedFailure: TuningFailure? = nil) {
        guard current != nil, let handle else { return }
        let state = handle.api.state(handle.pointer)
        bufferingWatch.observe(state: state, now: ProcessInfo.processInfo.systemUptime)
        if state == 3 { retryDelay = 6 }
        var width: UInt32 = 0, height: UInt32 = 0
        _ = handle.api.videoSize(handle.pointer, 0, &width, &height)
        hasVideo = width > 0 && height > 0
        if hasVideo {
            // A channel change can replace the vout while the media-player crop
            // variable still holds its old value. Apply it to the active vout,
            // including outputs recreated after a format change or reconnect.
            handle.queue.async { handle.refreshPicture() }
        }
        isPlaying = state == 3 && width > 0
        if isPlaying, tuningFailure != nil { tuningFailure = nil }
        if !isPlaying, let reportedFailure { tuningFailure = reportedFailure }
        isPaused = state == 4
        ended = state == 6
        failed = state == 7
        switch state {
        case 3 where hlsSegmentSize != nil: statusMessage = .message("hlsSegmentSize", [hlsSegmentSize ?? ""])
        case 3: statusMessage = width > 0 ? .message("videoResolution", [String(width), String(height)]) : .message("playbackNoVideo")
        case 4: statusMessage = .message("paused")
        case 5, 6: statusMessage = .message("playbackEnded")
        case 7: statusMessage = .message("playbackFailed")
        default: statusMessage = .message("playbackBuffering")
        }
    }
}

/// A short rebuffer can happen at any point in a healthy live stream.
struct PlaybackBufferingWatch {
    private var began: TimeInterval?

    @discardableResult
    mutating func observe(state: Int32, now: TimeInterval) -> Bool {
        guard state == 1 || state == 2 else { // libVLC Opening / Buffering
            began = nil
            return false
        }
        let start = began ?? now
        began = start
        return now - start >= 20
    }
}

/// SwiftUI may keep the previous surface alive during a full-screen transition.
/// Give each surface its own host so only the current parent sizes VLC's canvas.
final class VideoHost: NSView, NSGestureRecognizerDelegate {
    let canvas: VideoCanvas
    private let inMiniPlayer: Bool
    private var scalesCanvasDuringResize = false
    private var onDoubleClick: (() -> Void)?
    private lazy var doubleClick = NSClickGestureRecognizer(target: self, action: #selector(recognizedDoubleClick(_:)))
    override var isOpaque: Bool { true }

    init(canvas: VideoCanvas, inMiniPlayer: Bool = false) {
        self.canvas = canvas
        self.inMiniPlayer = inMiniPlayer
        super.init(frame: .zero)
        autoresizesSubviews = !inMiniPlayer
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        doubleClick.numberOfClicksRequired = 2
        doubleClick.buttonMask = 1
        doubleClick.delegate = self
        doubleClick.isEnabled = false
        addGestureRecognizer(doubleClick)
        if inMiniPlayer { canvas.showInMiniPlayer(self) }
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if !inMiniPlayer { canvas.workspaceDidMoveToWindow(self) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // The mini-player must receive the first click even over VLC's embedded view.
        return inMiniPlayer && hit != nil ? self : hit
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        inMiniPlayer || super.acceptsFirstMouse(for: event)
    }
    func setDoubleClickAction(_ action: (() -> Void)?) {
        onDoubleClick = action
        if doubleClick.isEnabled != (action != nil) { doubleClick.isEnabled = action != nil }
    }
    @objc private func recognizedDoubleClick(_ recognizer: NSClickGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        invokeDoubleClick()
    }
    func invokeDoubleClick() {
        guard canvas.superview === self else { return }
        onDoubleClick?()
    }
    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        canvas.superview === self && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
    }
    func setCornerRadius(_ radius: CGFloat) {
        if layer?.cornerRadius != radius { layer?.cornerRadius = radius }
    }
    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        scalesCanvasDuringResize = inMiniPlayer
    }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        guard scalesCanvasDuringResize else { return }
        scalesCanvasDuringResize = false
        needsLayout = true
        layoutSubtreeIfNeeded()
    }
    override func layout() {
        super.layout()
        guard canvas.superview === self else { return }
        let target = backingAlignedRect(bounds, options: .alignAllEdgesOutward)
        if scalesCanvasDuringResize, let layer, canvas.frame.width > 0, canvas.frame.height > 0 {
            // Scale the composed video without resizing the underlying VLC drawable.
            let source = canvas.frame
            let x = target.width / source.width
            let y = target.height / source.height
            let anchorX = layer.bounds.minX + layer.bounds.width * layer.anchorPoint.x
            let anchorY = layer.bounds.minY + layer.bounds.height * layer.anchorPoint.y
            var transform = CATransform3DMakeScale(x, y, 1)
            transform.m41 = target.minX - source.minX * x + anchorX * (x - 1)
            transform.m42 = target.minY - source.minY * y + anchorY * (y - 1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = transform
            CATransaction.commit()
            return
        }
        if let layer, !CATransform3DIsIdentity(layer.sublayerTransform) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = CATransform3DIdentity
            canvas.frame = target
            CATransaction.commit()
            return
        }
        // Unchanged frames must not repeatedly reshape VLC's drawing surface.
        if canvas.frame != target { canvas.frame = target }
    }
}

struct VideoSurface: NSViewRepresentable {
    let playback: Playback
    var cornerRadius: CGFloat = 0
    var onDoubleClick: (() -> Void)? = nil
    func makeNSView(context: Context) -> VideoHost {
        let view = VideoHost(canvas: playback.canvas)
        view.setCornerRadius(cornerRadius)
        view.setDoubleClickAction(onDoubleClick)
        return view
    }
    func updateNSView(_ nsView: VideoHost, context: Context) {
        nsView.setCornerRadius(cornerRadius)
        nsView.setDoubleClickAction(onDoubleClick)
        nsView.needsLayout = true
    }
}
