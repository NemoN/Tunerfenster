import Foundation

/// The Tunerfenster gateway produces aligned, independently decodable MPEG-TS segments.
/// Keep one TS demuxer open across renditions. Other HLS formats stay with VLC.
struct GatewayHLS {
    enum Handoff: Error { case direct(URL) }

    struct Variant {
        let url: URL
        let bandwidth: Int
        let width, height: Int
        var size: String { "\(width) × \(height)" }
    }

    struct Segment {
        let url: URL
        let duration: Double
    }

    struct Playlist {
        let first: Int
        let segments: [Segment]
    }

    struct Transfer {
        private(set) var bytes: UInt64 = 0
        private var samples = [(time: TimeInterval, count: Int)]()
        private let start = ProcessInfo.processInfo.systemUptime

        mutating func record(_ count: Int, at now: TimeInterval) {
            bytes += UInt64(count)
            samples.removeAll { $0.time <= now - 6 }
            samples.append((now, count))
        }

        func megabits(at now: TimeInterval) -> Double {
            let recent = samples.filter { $0.time > now - 6 }.reduce(0) { $0 + $1.count }
            return Double(recent) * 8 / min(6, max(1, now - start)) / 1_000_000
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private let master: URL
    private let session: URLSession
    let input = GatewaySegmentInput()

    init(master: URL) {
        self.master = master
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 18
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    func cancel() {
        session.invalidateAndCancel()
        input.cancel()
    }

    private func fetch(_ url: URL) async throws -> Data {
        let (data, reply) = try await session.data(from: url)
        if url == master, let response = reply as? HTTPURLResponse, response.statusCode == 307,
           let location = response.value(forHTTPHeaderField: "Location"),
           let direct = URL(string: location, relativeTo: master)?.absoluteURL.standardized,
           direct.scheme == master.scheme, direct.host == master.host, direct.port == master.port,
           direct.user == nil, direct.password == nil {
            let channel = master.deletingLastPathComponent()
            let expected = channel.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("stream/channel").appendingPathComponent(channel.lastPathComponent)
            if direct.path == expected.path { throw Handoff.direct(direct) }
        }
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard !data.isEmpty else { throw AppError.message("invalidResponse") }
        return data
    }

    private func lines(_ url: URL) async throws -> [String] {
        let data = try await fetch(url)
        guard data.count < 128 * 1024, let text = String(data: data, encoding: .utf8),
              text.hasPrefix("#EXTM3U") else { throw AppError.message("invalidResponse") }
        return text.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }

    private func resource(_ line: String, relativeTo base: URL, suffix: String) throws -> URL {
        guard let url = URL(string: line, relativeTo: base)?.absoluteURL.standardized,
              url.scheme == "https", url.host == master.host, url.port == master.port,
              url.user == nil, url.password == nil, url.path.hasSuffix(suffix),
              url.deletingLastPathComponent().path == master.deletingLastPathComponent().deletingLastPathComponent().path
        else { throw AppError.message("invalidResponse") }
        return url
    }

    private func variants() async throws -> [Variant] {
        var variants = [Variant]()
        var entries = try await lines(master).makeIterator()
        while let line = entries.next() {
            guard line.hasPrefix("#EXT-X-STREAM-INF:") else { continue }
            let attrs = line.dropFirst("#EXT-X-STREAM-INF:".count).components(separatedBy: ",")
            guard let rate = attrs.first(where: { $0.hasPrefix("BANDWIDTH=") }).flatMap({ Int($0.dropFirst(10)) }), rate > 0,
                  let size = attrs.first(where: { $0.hasPrefix("RESOLUTION=") })?.dropFirst(11).split(separator: "x"),
                  size.count == 2, let width = Int(size[0]), let height = Int(size[1]),
                  (1...8192).contains(width), (1...4320).contains(height),
                  let uri = entries.next() else { throw AppError.message("invalidResponse") }
            variants.append(.init(url: try resource(uri, relativeTo: master, suffix: ".m3u8"),
                                  bandwidth: rate, width: width, height: height))
        }
        guard !variants.isEmpty else { throw AppError.message("invalidResponse") }
        return variants.sorted { $0.bandwidth < $1.bandwidth }
    }

    private func playlist(_ variant: Variant) async throws -> Playlist {
        let lines = try await lines(variant.url)
        let prefix = "#EXT-X-MEDIA-SEQUENCE:"
        guard let seq = lines.first(where: { $0.hasPrefix(prefix) }).flatMap({ Int($0.dropFirst(prefix.count)) }),
              seq >= 0 else { throw AppError.message("invalidResponse") }
        var segments = [Segment]()
        var duration: Double?
        for line in lines {
            if line.hasPrefix("#EXTINF:") {
                duration = line.dropFirst(8).split(separator: ",").first.flatMap { Double($0) }
            } else if !line.hasPrefix("#") {
                guard let seconds = duration, seconds > 0, seconds <= 10 else { throw AppError.message("invalidResponse") }
                segments.append(.init(url: try resource(line, relativeTo: variant.url, suffix: ".ts"), duration: seconds))
                duration = nil
            }
        }
        return Playlist(first: seq, segments: segments)
    }

    private func segment(_ url: URL, deadline: Duration) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { try await fetch(url) }
            group.addTask { try await Task.sleep(for: deadline); throw URLError(.timedOut) }
            defer { group.cancelAll() }
            guard let data = try await group.next() else { throw CancellationError() }
            return data
        }
    }

    func run(ready: @MainActor @Sendable (Double?) -> Void,
             delivered: @escaping @MainActor @Sendable (Int, String) -> Void) async throws {
        defer { session.finishTasksAndInvalidate() }
        let ladder = try await variants()
        // The gateway's scaled renditions have square pixels, including for
        // anamorphic source material. A fixed rendition needs no output handover.
        await ready(ladder.dropLast().last.map { Double($0.width) / Double($0.height) })
        var level = 0, fastSegments = 0
        var next: Int?
        var initialProbe = true
        var continuity = TransportContinuity()
        var lastDelivery = ContinuousClock.now
        while !Task.isCancelled {
            let variant = ladder[level]
            let list: Playlist
            do {
                list = try await playlist(variant)
            } catch {
                try Task.checkCancellation()
                guard next != nil, lastDelivery.duration(to: .now) < .seconds(12) else { throw error }
                try await Task.sleep(for: .milliseconds(450))
                continue
            }
            let sequence = next ?? (list.first + max(0, list.segments.count - 3))
            guard sequence >= list.first else { throw AppError.message("playbackFailed") }
            let offset = sequence - list.first
            guard list.segments.indices.contains(offset) else {
                guard lastDelivery.duration(to: .now) < .seconds(14) else { throw URLError(.timedOut) }
                try await Task.sleep(for: .milliseconds(450))
                continue
            }
            let before = ProcessInfo.processInfo.systemUptime
            var data: Data
            do {
                data = try await segment(list.segments[offset].url, deadline: .seconds(level == 0 ? 10 : 3))
            } catch {
                try Task.checkCancellation()
                if level == 0 {
                    guard lastDelivery.duration(to: .now) < .seconds(12) else { throw error }
                    try await Task.sleep(for: .milliseconds(450))
                }
                level = 0; fastSegments = 0; next = sequence
                continue
            }
            let elapsed = max(0.001, ProcessInfo.processInfo.systemUptime - before)
            try Task.checkCancellation()
            let budget = Double(data.count) * 8 / elapsed * 0.70
            let target = ladder.lastIndex { Double($0.bandwidth) <= budget } ?? 0
            await delivered(data.count, variant.size)
            if initialProbe {
                initialProbe = false
                if target > level {
                    // Start decoding at the measured quality. Refetch the same interval
                    // so the bandwidth probe never becomes a visible low-resolution intro.
                    level = target
                    next = sequence
                    continue
                }
            }
            try continuity.join(&data)
            try input.append(data, duration: list.segments[offset].duration)
            lastDelivery = .now
            next = sequence + 1
            if target > level {
                fastSegments += 1
                if fastSegments >= 2 { level = target; fastSegments = 0 }
            } else {
                level = target; fastSegments = 0
            }
        }
        throw CancellationError()
    }
}

/// Each rendition has its own MPEG-TS continuity counters. Rebase them at segment
/// boundaries without changing timestamps, encoded frames or gaps within a segment.
struct TransportContinuity {
    private var last = [Int: UInt8]()

    mutating func join(_ segment: inout Data) throws {
        guard !segment.isEmpty, segment.count.isMultiple(of: 188) else { throw AppError.message("invalidResponse") }
        try segment.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            var shift = [Int: UInt8]()
            for i in stride(from: 0, to: bytes.count, by: 188) {
                guard bytes[i] == 0x47 else { throw AppError.message("invalidResponse") }
                let pid = Int(bytes[i + 1] & 31) << 8 | Int(bytes[i + 2])
                let header = bytes[i + 3], value = header & 15
                let advance: UInt8 = header & 0x10 == 0 ? 0 : 1
                let delta = shift[pid] ?? last[pid].map { ($0 &+ advance &- value) & 15 } ?? 0
                shift[pid] = delta
                let adjusted = (value + delta) & 15
                last[pid] = adjusted
                bytes[i + 3] = header & 0xf0 | adjusted
            }
        }
    }
}
