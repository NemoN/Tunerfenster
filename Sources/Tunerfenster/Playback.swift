import AppKit
import SwiftUI
import Darwin

typealias VLCRef = UnsafeMutableRawPointer

final class VLC: @unchecked Sendable {
    static let shared = Result { try VLC() }
    let library: UnsafeMutableRawPointer
    let libraryURL: URL
    let version: String
    let instance: VLCRef
    let mediaNew: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> VLCRef?
    let mediaOption: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void
    let mediaRelease: @convention(c) (VLCRef?) -> Void
    let mediaStats: @convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Int32
    let playerNew: @convention(c) (VLCRef?) -> VLCRef?
    let playerRelease: @convention(c) (VLCRef?) -> Void
    let setMedia: @convention(c) (VLCRef?, VLCRef?) -> Void
    let setView: @convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Void
    let setCrop: @convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void
    let play: @convention(c) (VLCRef?) -> Int32
    let stop: @convention(c) (VLCRef?) -> Void
    let state: @convention(c) (VLCRef?) -> Int32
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
        mediaOption = try bind("libvlc_media_add_option", (@convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void).self)
        mediaRelease = try bind("libvlc_media_release", (@convention(c) (VLCRef?) -> Void).self)
        mediaStats = try bind("libvlc_media_get_stats", (@convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Int32).self)
        playerNew = try bind("libvlc_media_player_new", (@convention(c) (VLCRef?) -> VLCRef?).self)
        playerRelease = try bind("libvlc_media_player_release", (@convention(c) (VLCRef?) -> Void).self)
        setMedia = try bind("libvlc_media_player_set_media", (@convention(c) (VLCRef?, VLCRef?) -> Void).self)
        setView = try bind("libvlc_media_player_set_nsobject", (@convention(c) (VLCRef?, UnsafeMutableRawPointer?) -> Void).self)
        setCrop = try bind("libvlc_video_set_crop_geometry", (@convention(c) (VLCRef?, UnsafePointer<CChar>?) -> Void).self)
        play = try bind("libvlc_media_player_play", (@convention(c) (VLCRef?) -> Int32).self)
        stop = try bind("libvlc_media_player_stop", (@convention(c) (VLCRef?) -> Void).self)
        state = try bind("libvlc_media_player_get_state", (@convention(c) (VLCRef?) -> Int32).self)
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
        // VLCKit also auto-saves when a player stops. The read-only config
        // target makes that path return before taking a nested config lock.
        arguments += ["--ignore-config", "--config=/dev/fd"]
        #if arch(arm64)
        // VLCKit 3.7.4 bundles an mpg123 ARM CPU probe that is unsafe across
        // simultaneous decoder starts. Prefer FFmpeg for MPEG audio while
        // keeping hardware video decoding and native DVB subtitles first.
        arguments.append("--codec=ffmpeghw,videotoolbox,dvbsub,ffmpeg,any")
        #endif
        if ProcessInfo.processInfo.arguments.contains("--check-playback") {
            arguments += ["--vout=dummy", "--aout=dummy", "--avcodec-hw=none"]
        }
        let strings = arguments.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let pointers = strings.map { $0.map { UnsafePointer<CChar>($0) } }
        guard let result = pointers.withUnsafeBufferPointer({ create(Int32(arguments.count), $0.baseAddress) }) else {
            throw AppError.message("vlcStartFailed")
        }
        instance = result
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

    func updateVideoCrop(for player: VLCRef) {
        // VLC's cropped video output can corrupt bitmap subtitle rendering.
        // Retain the top-line crop when subtitles are disabled.
        if currentSubtitleTrack(player) >= 0 {
            setCrop(player, nil)
        } else {
            "0+1+0+0".withCString { setCrop(player, $0) }
        }
    }

    func statistics(for player: VLCRef, media: VLCRef, includeVideoSize: Bool = true) -> StreamStatistics? {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: StreamStatistics.byteCount, alignment: 4)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: StreamStatistics.byteCount)
        guard mediaStats(media, buffer) != 0 else { return nil }
        var width: UInt32 = 0, height: UInt32 = 0
        if includeVideoSize { _ = videoSize(player, 0, &width, &height) }
        return StreamStatistics(buffer: UnsafeRawBufferPointer(start: buffer, count: StreamStatistics.byteCount),
                                width: width, height: height)
    }

}

private final class PlayerHandle: @unchecked Sendable {
    let api: VLC
    let pointer: VLCRef
    let canvas: VideoCanvas
    let queue = DispatchQueue(label: "de.local.Tunerfenster.player", qos: .userInitiated)
    // Keep the media_new reference until the player has stopped using it.
    // Sampling must not retain/release it while VLC's input thread can
    // change the same non-atomic libVLC 3 media reference count.
    private var media: VLCRef?

    init(api: VLC, pointer: VLCRef, canvas: VideoCanvas) {
        self.api = api; self.pointer = pointer; self.canvas = canvas
    }

    func installMedia(_ newMedia: VLCRef) {
        dispatchPrecondition(condition: .onQueue(queue))
        api.setMedia(pointer, newMedia)
        if let media { api.mediaRelease(media) }
        media = newMedia
    }

    func statistics(includeVideoSize: Bool = true) -> StreamStatistics? {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let media else { return nil }
        return api.statistics(for: pointer, media: media, includeVideoSize: includeVideoSize)
    }

    deinit {
        let api = api, pointer = pointer, canvas = canvas, media = media
        // VLC's stop can wait for its main-thread video teardown. Never block AppKit.
        queue.async {
            api.stop(pointer)
            api.setView(pointer, nil)
            api.playerRelease(pointer)
            if let media { api.mediaRelease(media) }
            DispatchQueue.main.async { withExtendedLifetime(canvas) {} }
        }
    }
}

final class VideoCanvas: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { NSColor.black.setFill(); dirtyRect.fill() }
}

struct PlaybackTrack: Equatable, Identifiable, Sendable {
    let id: Int32
    let name: String
}

@MainActor
final class Playback: ObservableObject {
    let canvas = VideoCanvas(frame: .zero)
    @Published private var statusMessage: AppError = .message("playbackConnecting")
    var status: String { statusMessage.localizedDescription }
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
    var usesAlternateAudioTrack: Bool {
        guard let defaultAudioTrack else { return false }
        return selectedAudioTrack != defaultAudioTrack
    }
    private var trackScope: String?
    private var audioTracksRestored = false
    private var subtitleTracksRestored = false
    private var resumeTarget: Double?
    private var resumeRequested: Date?
    private var handle: PlayerHandle?
    private var current: String?
    private var isNetworkStream = false
    private var networkSamplePending = false
    private var networkSample: (revision: UUID, counter: StreamThroughputSampler.Counter)?
    private var lastStart = Date.distantPast
    private var muted = true
    private var retryDelay: TimeInterval = 6

    init() {
        do {
            let api = try VLC.shared.get()
            guard let pointer = api.playerNew(api.instance) else { throw AppError.message("vlcPlayerFailed") }
            handle = PlayerHandle(api: api, pointer: pointer, canvas: canvas)
            api.setView(pointer, Unmanaged.passUnretained(canvas).toOpaque())
            "0+1+0+0".withCString { api.setCrop(pointer, $0) }
        } catch { statusMessage = .wrapping(error) }
    }

    func start(url: URL, key: String, resumeAt: Double = 0) {
        guard let handle else { return }
        let changed = current != key
        let state = handle.api.state(handle.pointer)
        let stalled = [0, 5, 6, 7].contains(state) || Date().timeIntervalSince(lastStart) > 20 && [1, 2].contains(state)
        guard changed || stalled && Date().timeIntervalSince(lastStart) > retryDelay else { updateStatus(); return }
        retryDelay = changed ? 6 : min(60, retryDelay * 2)
        current = key
        isNetworkStream = !url.isFileURL
        trackScope = [url.host ?? "", url.port.map(String.init) ?? "", key].joined(separator: "|")
        audioTracksRestored = false; subtitleTracksRestored = false; audioTracks = []; subtitleTracks = []
        defaultAudioTrack = nil; selectedAudioTrack = -1; selectedSubtitleTrack = -1
        streamRevision = UUID()
        lastStart = Date()
        statusMessage = .message(changed ? "playbackConnecting" : "playbackReconnecting")
        isPlaying = false; hasVideo = false
        isPaused = false; ended = false; failed = false; positionSeconds = 0; durationSeconds = 0; canSeek = false; timelineEstimated = false
        resumeTarget = resumeAt.isFinite && resumeAt > 0 ? resumeAt : nil
        resumeRequested = nil; restoringPosition = resumeTarget != nil; resumeFailed = false
        let muted = muted
        handle.queue.async {
            let api = handle.api, player = handle.pointer
            api.stop(player)
            // TVHeadend's short-lived ticket authorizes VLC without exposing a password.
            guard let media = url.absoluteString.withCString({ api.mediaNew(api.instance, $0) }) else { return }
            let options = [":network-caching=1000", ":http-user-agent=\(AppInfo.userAgent)", ":no-video-title-show", ":no-audio-time-stretch"]
            for option in options { option.withCString { api.mediaOption(media, $0) } }
            handle.installMedia(media)
            api.mute(player, muted ? 1 : 0)
            _ = api.play(player)
            api.mute(player, muted ? 1 : 0)
        }
    }

    func setMuted(_ value: Bool) {
        muted = value
        guard let handle else { return }
        handle.queue.async { handle.api.mute(handle.pointer, value ? 1 : 0) }
    }

    func stop() {
        guard current != nil else { return }
        current = nil
        trackScope = nil; audioTracksRestored = false; subtitleTracksRestored = false; audioTracks = []; subtitleTracks = []
        defaultAudioTrack = nil; selectedAudioTrack = -1; selectedSubtitleTrack = -1
        streamRevision = UUID()
        isPlaying = false; hasVideo = false
        isPaused = false; ended = false; failed = false; positionSeconds = 0; durationSeconds = 0; canSeek = false; timelineEstimated = false
        resumeTarget = nil; resumeRequested = nil; restoringPosition = false; resumeFailed = false
        statusMessage = .message("playbackStopped")
        guard let handle else { return }
        handle.queue.async { handle.api.stop(handle.pointer) }
    }

    func updateTracks() async {
        guard current != nil, let handle else { return }
        let revision = streamRevision
        let result: ([PlaybackTrack], [PlaybackTrack], Int32, Int32) = await withCheckedContinuation { continuation in
            handle.queue.async {
                let api = handle.api, player = handle.pointer
                continuation.resume(returning: (api.tracks(for: player, subtitles: false), api.tracks(for: player, subtitles: true),
                                                api.currentAudioTrack(player), api.currentSubtitleTrack(player)))
            }
        }
        guard !Task.isCancelled, revision == streamRevision, current != nil else { return }
        audioTracks = result.0; subtitleTracks = result.1
        if defaultAudioTrack == nil {
            defaultAudioTrack = result.2 >= 0 ? result.2 : result.0.first(where: { $0.id >= 0 })?.id
        }
        selectedAudioTrack = result.2; selectedSubtitleTrack = result.3
        if !audioTracksRestored, !audioTracks.isEmpty {
            audioTracksRestored = restoreTrack(subtitles: false)
        }
        if !subtitleTracksRestored, !subtitleTracks.isEmpty {
            subtitleTracksRestored = restoreTrack(subtitles: true)
        }
    }

    func chooseTrack(_ track: PlaybackTrack, subtitles: Bool) {
        guard let handle, let scope = trackScope else { return }
        var stored = UserDefaults.standard.dictionary(forKey: "playbackTrackPreferences") as? [String: String] ?? [:]
        stored[scope + (subtitles ? "|subtitle" : "|audio")] = track.id == -1 ? "__off__" : track.name
        UserDefaults.standard.set(stored, forKey: "playbackTrackPreferences")
        if subtitles { selectedSubtitleTrack = track.id } else { selectedAudioTrack = track.id }
        handle.queue.async {
            if subtitles {
                if handle.api.selectSubtitleTrack(handle.pointer, track.id) == 0 {
                    handle.api.updateVideoCrop(for: handle.pointer)
                }
            } else { _ = handle.api.selectAudioTrack(handle.pointer, track.id) }
        }
    }

    private func restoreTrack(subtitles: Bool) -> Bool {
        guard let scope = trackScope, let handle else { return false }
        guard let stored = (UserDefaults.standard.dictionary(forKey: "playbackTrackPreferences") as? [String: String])?[scope + (subtitles ? "|subtitle" : "|audio")] else { return true }
        let tracks = subtitles ? subtitleTracks : audioTracks
        let matches = tracks.filter { stored == "__off__" ? $0.id == -1 : $0.name == stored }
        guard matches.count == 1, let track = matches.first else { return matches.count > 1 }
        if subtitles { selectedSubtitleTrack = track.id } else { selectedAudioTrack = track.id }
        handle.queue.async {
            if subtitles {
                if handle.api.selectSubtitleTrack(handle.pointer, track.id) == 0 {
                    handle.api.updateVideoCrop(for: handle.pointer)
                }
            } else { _ = handle.api.selectAudioTrack(handle.pointer, track.id) }
        }
        return true
    }

    func statisticsSnapshot() async -> StreamStatistics? {
        guard current != nil, let handle, !Task.isCancelled else { return nil }
        let revision = streamRevision
        let result: StreamStatistics? = await withCheckedContinuation { continuation in
            handle.queue.async {
                continuation.resume(returning: handle.statistics())
            }
        }
        guard !Task.isCancelled, revision == streamRevision, current != nil else { return nil }
        return result
    }

    func sampleNetworkThroughput() -> (revision: UUID, counter: StreamThroughputSampler.Counter)? {
        guard current != nil, isNetworkStream, let handle else { return nil }
        let revision = streamRevision
        // A VLC operation can stall this queue. Keep at most one sample queued per player.
        if !networkSamplePending {
            networkSamplePending = true
            handle.queue.async { [weak self] in
                let stats = handle.statistics(includeVideoSize: false)
                let sample = stats.map {
                    StreamThroughputSampler.Counter(bytes: $0.readBytes, time: ProcessInfo.processInfo.systemUptime)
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

    func updateStatus() {
        guard current != nil, let handle else { return }
        let state = handle.api.state(handle.pointer)
        var width: UInt32 = 0, height: UInt32 = 0
        _ = handle.api.videoSize(handle.pointer, 0, &width, &height)
        hasVideo = width > 0 && height > 0
        if hasVideo {
            // A channel change can replace the vout while the media-player crop
            // variable still holds its old value. Apply it to the active vout,
            // including outputs recreated after a format change or reconnect.
            handle.queue.async { handle.api.updateVideoCrop(for: handle.pointer) }
        }
        isPlaying = state == 3 && width > 0
        isPaused = state == 4
        ended = state == 6
        failed = state == 7
        switch state {
        case 3: statusMessage = width > 0 ? .message("videoResolution", [String(width), String(height)]) : .message("playbackNoVideo")
        case 4: statusMessage = .message("paused")
        case 5, 6: statusMessage = .message("playbackEnded")
        case 7: statusMessage = .message("playbackFailed")
        default: statusMessage = .message("playbackBuffering")
        }
    }
}

/// SwiftUI may keep the previous surface alive during a full-screen transition.
/// Give each surface its own host so only the current parent sizes VLC's canvas.
final class VideoHost: NSView, NSGestureRecognizerDelegate {
    let canvas: VideoCanvas
    private var onDoubleClick: (() -> Void)?
    private lazy var doubleClick = NSClickGestureRecognizer(target: self, action: #selector(recognizedDoubleClick(_:)))
    override var isOpaque: Bool { true }

    init(canvas: VideoCanvas) {
        self.canvas = canvas
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        doubleClick.numberOfClicksRequired = 2
        doubleClick.buttonMask = 1
        doubleClick.delegate = self
        doubleClick.isEnabled = false
        addGestureRecognizer(doubleClick)
        addSubview(canvas)
        canvas.autoresizingMask = [.width, .height]
        canvas.frame = bounds
    }
    required init?(coder: NSCoder) { nil }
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
    override func layout() {
        super.layout()
        guard canvas.superview === self else { return }
        let target = backingAlignedRect(bounds, options: .alignAllEdgesOutward)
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
