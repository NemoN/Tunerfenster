import AppKit

private typealias VideoLock = @convention(c) (VLCRef?, UnsafeMutablePointer<VLCRef?>?) -> VLCRef?
private typealias VideoUnlock = @convention(c) (VLCRef?, VLCRef?, UnsafePointer<VLCRef?>?) -> Void
private typealias VideoDisplay = @convention(c) (VLCRef?, VLCRef?) -> Void
private typealias VideoSetup = @convention(c) (UnsafeMutablePointer<VLCRef?>?, UnsafeMutablePointer<CChar>?,
    UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?) -> UInt32
private typealias VideoCleanup = @convention(c) (VLCRef?) -> Void

/// Keep the presented picture independent of VLC's per-resolution video output.
/// Each VLC format owns its scratch buffer until its cleanup callback returns.
final class GatewayVideoOutput: @unchecked Sendable {
    private typealias SetCallbacks = @convention(c) (VLCRef?, VideoLock?, VideoUnlock?, VideoDisplay?, VLCRef?) -> Void
    private typealias SetFormat = @convention(c) (VLCRef?, VideoSetup?, VideoCleanup?) -> Void

    private final class Format {
        let output: GatewayVideoOutput
        let width, height, pitch: Int
        let pixels: UnsafeMutableRawPointer
        init(output: GatewayVideoOutput, width: Int, height: Int) {
            self.output = output
            self.width = width
            self.height = height
            pitch = (width * 4 + 31) & ~31
            pixels = .allocate(byteCount: pitch * height, alignment: 32)
        }
        deinit { pixels.deallocate() }

        func image() -> CGImage? {
            let copy = Data(bytes: pixels, count: pitch * height)
            guard let provider = CGDataProvider(data: copy as CFData) else { return nil }
            let bitmap = CGBitmapInfo.byteOrder32Little.union(.init(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: pitch, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap,
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private enum Destination {
        case live(aspect: Double, present: @MainActor (CGImage) -> Void)
        case thumbnail(@Sendable (CGImage) -> Void)
    }
    private let destination: Destination
    private let lock = NSLock()
    private var pending: CGImage?

    init(aspect: Double, present: @escaping @MainActor (CGImage) -> Void) {
        destination = .live(aspect: aspect, present: present)
    }

    init(thumbnail: @escaping @Sendable (CGImage) -> Void) {
        destination = .thumbnail(thumbnail)
    }

    func install(api: VLC, player: VLCRef) -> Bool {
        guard let callbacks = dlsym(api.library, "libvlc_video_set_callbacks"),
              let format = dlsym(api.library, "libvlc_video_set_format_callbacks") else { return false }
        unsafeBitCast(format, to: SetFormat.self)(player, { opaque, chroma, w, h, pitch, lines in
            guard let opaque, let context = opaque.pointee, let chroma, let w, let h, let pitch, let lines,
                  (1...8192).contains(w.pointee), (1...4320).contains(h.pointee) else { return 0 }
            let output = Unmanaged<GatewayVideoOutput>.fromOpaque(context).takeUnretainedValue()
            let width: Int, height: Int
            switch output.destination {
            case .live(let aspect, _):
                height = Int(h.pointee)
                width = Int((Double(height) * aspect).rounded())
            case .thumbnail:
                let scale = min(1, 320 / Double(w.pointee), 200 / Double(h.pointee))
                width = max(1, Int((Double(w.pointee) * scale).rounded()))
                height = max(1, Int((Double(h.pointee) * scale).rounded()))
            }
            guard (1...8192).contains(width) else { return 0 }
            let frame = Format(output: output, width: width, height: height)
            memcpy(chroma, "RV32", 4)
            w.pointee = UInt32(width)
            h.pointee = UInt32(height)
            pitch.pointee = UInt32(frame.pitch)
            lines.pointee = h.pointee
            opaque.pointee = Unmanaged.passRetained(frame).toOpaque()
            return 1
        }, { context in
            if let context { Unmanaged<Format>.fromOpaque(context).release() }
        })
        unsafeBitCast(callbacks, to: SetCallbacks.self)(player, { context, planes in
            guard let context, let planes else { return nil }
            planes.pointee = Unmanaged<Format>.fromOpaque(context).takeUnretainedValue().pixels
            return nil
        }, nil, { context, _ in
            guard let context else { return }
            let frame = Unmanaged<Format>.fromOpaque(context).takeUnretainedValue()
            if let image = frame.image() { frame.output.enqueue(image) }
        }, Unmanaged.passUnretained(self).toOpaque())
        return true
    }

    /// Keep at most one undisplayed frame while AppKit is busy resizing a window.
    private func enqueue(_ image: CGImage) {
        if case .thumbnail(let receive) = destination { receive(image); return }
        let schedule = lock.withLock {
            let empty = pending == nil
            pending = image
            return empty
        }
        if schedule {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let frame = self.lock.withLock { let frame = self.pending; self.pending = nil; return frame }
                if let frame, case .live(_, let present) = self.destination { present(frame) }
            }
        }
    }
}
