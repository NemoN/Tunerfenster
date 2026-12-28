import Foundation

/// Only independently coded pictures already delivered by this subscription.
/// No extra subscription, server seek, or duplicate timeshift file.
final class HTSPPreviewCache: @unchecked Sendable {
    private struct Sample {
        let time: TimeInterval
        let stream: Int64
        let payload: Data
        let mux: HTSPTransportStream
    }

    private let lock = NSLock()
    private let byteLimit: Int
    private var bytes = 0
    private var samples = [Sample]()

    init(byteLimit: Int = 32 * 1024 * 1024) { self.byteLimit = byteLimit }

    func capture(_ message: [String: HTSPValue], mux: HTSPTransportStream, at time: TimeInterval) {
        guard message["frametype"]?.integer == Int64(UInt8(ascii: "I")), time.isFinite,
              let stream = message["stream"]?.integer, case .binary(let payload) = message["payload"],
              !payload.isEmpty, payload.count <= byteLimit else { return }
        lock.withLock {
            if let last = samples.last, abs(last.time - time) < 2 { return }
            guard let video = mux.previewMux(for: stream) else { return }
            while bytes + payload.count > byteLimit || samples.count >= 900 {
                bytes -= samples.removeFirst().payload.count
            }
            samples.append(Sample(time: time, stream: stream, payload: payload, mux: video))
            bytes += payload.count
        }
    }

    func reader(at time: TimeInterval) -> (any LiveInputReader)? {
        lock.withLock {
            guard let sample = samples.min(by: { abs($0.time - time) < abs($1.time - time) }),
                  abs(sample.time - time) <= 2.5 else { return nil }
            return StillReader(sample: sample)
        }
    }

    /// VLC needs several access units to prime its video decoder. Repeat just
    /// the selected picture with advancing timestamps on VLC's reader thread.
    private final class StillReader: LiveInputReader, @unchecked Sendable {
        private let sample: Sample
        private var mux: HTSPTransportStream
        private var frame = 0
        private var packet = Data()
        private var cursor = 0
        private let lock = NSLock()
        private var cancelled = false

        init(sample: Sample) {
            self.sample = sample
            mux = sample.mux
        }

        func read(into bytes: UnsafeMutablePointer<UInt8>, count: Int) -> Int {
            guard !lock.withLock({ cancelled }) else { return -1 }
            if cursor == packet.count {
                guard frame < 12 else { return 0 }
                let timestamp = Int64(90_000 + frame * 1800)
                guard let next = mux.packet(["stream": .integer(sample.stream), "pts": .integer(timestamp),
                                             "payload": .binary(sample.payload)]) else { return -1 }
                packet = next
                cursor = 0
                frame += 1
            }
            let length = min(count, packet.count - cursor)
            packet.copyBytes(to: bytes, from: cursor..<(cursor + length))
            cursor += length
            return length
        }

        func cancel() { lock.withLock { cancelled = true } }
    }
}
