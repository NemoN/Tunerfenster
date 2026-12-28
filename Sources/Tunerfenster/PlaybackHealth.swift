import Foundation

/// Detect stopped output counters even when the decoder still reports Playing.
struct PlaybackHealth {
    enum Failure: String { case video = "videoStall", audio = "audioStall", input = "inputStall" }
    private var video: (UInt32, TimeInterval)?
    private var audio: (UInt32, TimeInterval)?
    private var attempts = [TimeInterval]()

    mutating func suspend() { video = nil; audio = nil }

    mutating func observe(video frames: UInt32?, audio samples: UInt32?, now: TimeInterval) -> Failure? {
        func sample(_ value: UInt32?, _ last: inout (UInt32, TimeInterval)?) -> Bool {
            guard let value else { last = nil; return false }
            if value != last?.0 { last = (value, now) }
            return now - (last?.1 ?? now) >= 12
        }
        let pictureStopped = sample(frames, &video)
        let soundStopped = sample(samples, &audio)
        guard pictureStopped || soundStopped else { return nil }
        attempts.removeAll { now - $0 >= 180 }
        guard attempts.count < 3 else { return nil }
        attempts.append(now)
        suspend()
        return pictureStopped ? .video : .audio
    }
}
