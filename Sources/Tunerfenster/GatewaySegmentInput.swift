import Foundation

/// VLC treats nonseekable callback media as a live source. Feed its decoder on the
/// media clock, independently of the bursts in which HTTP segments arrive.
final class GatewaySegmentInput: LiveInputReader, @unchecked Sendable {
    private struct Segment {
        let data: Data
        let duration: TimeInterval
        let marks: [(offset: Int, time: TimeInterval)]

        init(_ data: Data, duration: TimeInterval) {
            self.data = data
            self.duration = duration
            // FFmpeg carries a single program clock per rendition. Index PCRs so
            // a large keyframe is available in full before its presentation time.
            marks = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var first: Int64?
                var marks = [(Int, TimeInterval)]()
                for i in stride(from: 0, to: bytes.count, by: 188) {
                    guard bytes[i + 3] & 0x20 != 0, bytes[i + 4] >= 7, bytes[i + 5] & 0x10 != 0 else { continue }
                    var ticks: Int64 = 0
                    for j in 6...9 { ticks = ticks << 8 | Int64(bytes[i + j]) }
                    ticks = ticks << 1 | Int64(bytes[i + 10] >> 7)
                    let base = first ?? ticks
                    first = base
                    let time = Double((ticks - base) & 0x1ffffffff) / 90_000
                    if time <= duration { marks.append((i, time)) }
                }
                return marks
            }
        }

        func readableBytes(at offsetTime: TimeInterval) -> Int {
            if offsetTime >= duration { return data.count }
            guard offsetTime >= 0 else { return 0 }
            if marks.isEmpty { return 188 * Int(Double(data.count / 188) * offsetTime / duration) }
            return marks.first { $0.time > offsetTime }?.offset ?? data.count
        }
    }

    private let condition = NSCondition()
    private var segments = [Segment]()
    private var cursor = 0
    private var headStart: TimeInterval?
    private var cancelled = false

    func append(_ data: Data, duration: TimeInterval) throws {
        guard !data.isEmpty, data.count.isMultiple(of: 188), duration.isFinite, duration > 0 else {
            throw AppError.message("invalidResponse")
        }
        let segment = Segment(data, duration: duration)
        condition.lock(); defer { condition.unlock() }
        guard !cancelled else { throw CancellationError() }
        guard segments.count < 12 else { throw AppError.message("playbackFailed") }
        if segments.isEmpty, let start = headStart {
            // After starvation, resume at normal speed instead of bursting late data.
            headStart = max(start, ProcessInfo.processInfo.systemUptime)
        }
        segments.append(segment)
        condition.signal()
    }

    func read(into bytes: UnsafeMutablePointer<UInt8>, count: Int) -> Int {
        condition.lock(); defer { condition.unlock() }
        while !cancelled {
            guard let segment = segments.first, headStart != nil || segments.count >= 3 else {
                condition.wait()
                continue
            }
            let now = ProcessInfo.processInfo.systemUptime
            let start = headStart ?? now
            headStart = start
            let limit = segment.readableBytes(at: now - start + 0.8)
            if limit > cursor {
                let length = min(count, limit - cursor)
                segment.data.copyBytes(to: bytes, from: cursor..<(cursor + length))
                cursor += length
                if cursor == segment.data.count {
                    segments.removeFirst()
                    cursor = 0
                    headStart = max(start + segment.duration, now)
                }
                return length
            }
            _ = condition.wait(until: Date(timeIntervalSinceNow: 0.02))
        }
        return -1
    }

    func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }
}
