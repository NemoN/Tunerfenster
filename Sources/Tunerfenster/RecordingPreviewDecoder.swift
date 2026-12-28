import AVFoundation
import CoreGraphics

/// Keep the media index and decoder for the lifetime of a single drag.
@MainActor
final class RecordingPreviewDecoder {
    private let url: URL
    private let estimated: Bool
    private var generator: AVAssetImageGenerator?
    private var hasNativeFrame = false
    private lazy var vlc = VLCPreviewDecoder(url: url, estimated: estimated)

    init(url: URL, estimated: Bool) {
        self.url = url
        self.estimated = estimated
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: 320, height: 200)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        self.generator = generator
    }

    func image(at seconds: Double, duration: Double) async -> CGImage? {
        guard seconds.isFinite, duration.isFinite, duration > 0, !Task.isCancelled else { return nil }
        if let generator {
            if let frame = try? await nativeFrame(using: generator, seconds: seconds, duration: duration) {
                guard !Task.isCancelled else { return nil }
                hasNativeFrame = true
                return frame
            }
            guard !Task.isCancelled else { return nil }
            // For unsupported containers (e.g. Matroska), use VLC for the rest
            // of the drag. An isolated bad frame in a supported file can retry.
            if !hasNativeFrame { self.generator = nil }
        }
        return await vlc.image(at: seconds, duration: duration)
    }

    private func nativeFrame(using generator: AVAssetImageGenerator, seconds: Double, duration: Double) async throws -> CGImage? {
        let asset = generator.asset
        let cancel: @Sendable () -> Void = {
            asset.cancelLoading()
            generator.cancelAllCGImageGeneration()
        }
        // Some DVR files allow playback but have no usable seek index. Give
        // VLC a chance instead of waiting indefinitely for a native image.
        let timeout = Task {
            try await Task.sleep(for: .seconds(3))
            cancel()
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            let length = try await asset.load(.duration).seconds
            guard length.isFinite, length > 0 else { return nil }
            try Task.checkCancellation()
            // Estimated timelines use a fraction of the file, as in playback.
            let time = estimated ? (seconds / duration) * length : seconds
            let target = CMTime(seconds: min(max(0, time), max(0, length - 0.05)), preferredTimescale: 600)
            let result = try await generator.image(at: target)
            guard abs(result.actualTime.seconds - target.seconds) <= 0.3 else { return nil }
            return result.image
        } onCancel: { cancel() }
    }
}

/// A silent, offscreen decoder. Recordings reuse the player across seeks,
/// while a finite timeshift sample is closed as soon as its first frame arrives.
final class VLCPreviewDecoder: @unchecked Sendable {
    private static let worker = DispatchQueue(label: "de.local.Tunerfenster.recordingPreview", qos: .userInitiated)
    private enum Input {
        case recording(URL)
        case timeshift(any LiveInputReader)
    }
    private let input: Input
    private let estimated: Bool
    private let frames = NSCondition()
    private var latest: CGImage?
    private var cancelled = false
    // Only the worker opens, seeks and closes the player.
    private var player: Player?

    init(url: URL, estimated: Bool) {
        input = .recording(url)
        self.estimated = estimated
    }

    init(timeshift reader: any LiveInputReader) {
        input = .timeshift(reader)
        estimated = false
    }

    func firstFrame() async -> CGImage? {
        guard case .timeshift = input else { return nil }
        return await run { self.open(duration: nil, until: Date().addingTimeInterval(2.5)) }
    }

    deinit {
        if let player { Self.worker.async { player.close() } }
    }

    func image(at seconds: Double, duration: Double) async -> CGImage? {
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return nil }
        return await run { self.decode(seconds: seconds, duration: duration) }
    }

    private func run(_ work: @escaping @Sendable () -> CGImage?) async -> CGImage? {
        return await withTaskCancellationHandler {
            await withCheckedContinuation { result in
                Self.worker.async {
                    result.resume(returning: self.frames.withLock({ self.cancelled }) ? nil : work())
                }
            }
        } onCancel: {
            if case .timeshift(let reader) = self.input { reader.cancel() }
            self.frames.withLock {
                self.cancelled = true
                self.frames.broadcast()
            }
        }
    }

    private func receive(_ image: CGImage) {
        frames.withLock {
            latest = image
            frames.signal()
        }
    }

    private func nextFrame(until deadline: Date) -> CGImage? {
        frames.lock()
        defer { frames.unlock() }
        while latest == nil && !cancelled {
            if !frames.wait(until: deadline) { return nil }
        }
        let image = latest
        latest = nil
        return cancelled ? nil : image
    }

    private func open(duration: Double?, until deadline: Date) -> CGImage? {
        frames.withLock { latest = nil }
        player = Player(input: input, duration: duration) { [weak self] image in self?.receive(image) }
        guard let player else { return nil }
        let first = nextFrame(until: deadline)
        if first == nil || duration == nil {
            player.close()
            self.player = nil
        }
        return first
    }

    private func decode(seconds: Double, duration: Double) -> CGImage? {
        let deadline = Date().addingTimeInterval(4)
        if let player, [5, 6, 7].contains(player.api.state(player.handle)) {
            player.close()
            self.player = nil
        }
        if player == nil {
            guard let first = open(duration: duration, until: deadline), let player else { return nil }
            if seconds <= 0 {
                player.api.setPause(player.handle, 1)
                return first
            }
        }
        guard let player else { return nil }
        let api = player.api, handle = player.handle
        defer { api.setPause(handle, 1) }
        guard api.isSeekable(handle) != 0 else { return nil }
        let target = min(max(0, seconds), max(0, duration - 0.25))
        // A byte seek too close to EOF can land after the last keyframe.
        let nearEnd = duration - target < 3
        let seek = max(0, target - (nearEnd ? 2.5 : 0.5))
        let fractional = estimated || api.getLength(handle) <= 0
        func playbackSeconds() -> Double {
            fractional ? Double(api.getPosition(handle)) * duration : Double(api.getTime(handle)) / 1000
        }
        let beforeSeek = playbackSeconds()
        frames.withLock { latest = nil }
        if fractional {
            api.setPosition(handle, Float(seek / duration))
        } else {
            api.setTime(handle, Int64(seek * 1000))
        }
        api.setPause(handle, 0)
        // VLC immediately echoes the requested position, even while displaying
        // buffered pictures from before the seek. Wait for a new clock sample
        // from the demuxer and take the subsequent picture.
        var reachedTarget = false
        var tailFrame: CGImage?
        let tolerance = fractional ? min(15, max(3, duration * 0.005)) : 3
        while Date() < deadline {
            guard let frame = nextFrame(until: min(deadline, Date().addingTimeInterval(0.25))) else {
                if frames.withLock({ cancelled }) { return nil }
                switch api.state(handle) {
                case 6: return tailFrame
                case 5, 7: return nil
                default: break
                }
                continue
            }
            if reachedTarget { return frame }
            let time = playbackSeconds()
            let newSample = abs(time - beforeSeek) > 0.02 && abs(time - seek) > 0.02
            reachedTarget = newSample && time >= target - 0.4 && time <= target + tolerance
            if nearEnd { tailFrame = frame }
        }
        return nil
    }

    private final class Player: @unchecked Sendable {
        let api: VLC
        let handle: VLCRef
        private let media: VLCRef
        private let output: GatewayVideoOutput

        init?(input: Input, duration: Double?, receive: @escaping @Sendable (CGImage) -> Void) {
            guard case .success(let api) = VLC.shared else { return nil }
            let source: VLCRef?
            switch input {
            case .recording(let url): source = url.absoluteString.withCString { api.mediaNew(api.instance, $0) }
            case .timeshift(let reader): source = api.media(for: reader)
            }
            guard let media = source else { return nil }
            guard let handle = api.playerNew(api.instance) else { api.mediaRelease(media); return nil }
            self.api = api
            self.media = media
            self.handle = handle
            output = GatewayVideoOutput(thumbnail: receive)
            let options = duration.map { [":network-caching=150", ":file-caching=100", $0 > 3 ? ":rate=4" : ":rate=1"] }
                ?? [":demux=ts", ":live-caching=40", ":file-caching=40", ":network-caching=40",
                    ":no-ts-trust-pcr", ":avcodec-threads=1", ":no-drop-late-frames"]
            for option in options + [":no-audio", ":no-spu", ":avcodec-hw=none", ":no-sub-autodetect-file", ":clock-jitter=0"] {
                option.withCString { api.mediaOption(media, $0) }
            }
            api.setMedia(handle, media)
            guard output.install(api: api, player: handle), api.play(handle) == 0 else {
                close()
                return nil
            }
        }

        func close() {
            withExtendedLifetime(output) {
                api.stop(handle)
                api.playerRelease(handle)
                api.mediaRelease(media)
            }
        }
    }
}
