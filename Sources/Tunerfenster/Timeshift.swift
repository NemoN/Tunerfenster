import Foundation
import Darwin

enum TimeshiftMode: String, CaseIterable {
    case off, server, client, both

    static let preferenceKey = "timeshiftMode"
    static func load(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .both
    }

    var allowsServer: Bool { self == .server || self == .both }
    var allowsClient: Bool { self == .client || self == .both }

    func prefersHTSP(profile: StreamingProfile?) -> Bool {
        (profile?.htsp ?? true) && (allowsServer || profile?.http == false)
    }

    var title: String { L10n.text("timeshiftMode" + rawValue.capitalized) }
}

struct LocalTimeshiftLimits: Equatable, Sendable {
    enum Duration: Int, CaseIterable, Sendable {
        case oneMinute = 1, fiveMinutes = 5, fifteenMinutes = 15, halfHour = 30
        case oneHour = 60, twoHours = 120, fourHours = 240, eightHours = 480, oneDay = 1440

        var title: String {
            rawValue < 60 ? L10n.text("minutesDuration", String(rawValue))
                : L10n.text("timeshiftHours", String(rawValue / 60))
        }
    }

    enum Storage: Int, CaseIterable, Sendable {
        case mib16 = 16, mib64 = 64, mib128 = 128, mib256 = 256, mib512 = 512
        case gib1 = 1024, gib2 = 2048, gib4 = 4096, gib8 = 8192, gib16 = 16384, gib32 = 32768

        var title: String { rawValue < 1024 ? "\(rawValue) MiB" : "\(rawValue / 1024) GiB" }
    }

    static let durationKey = "localTimeshiftDurationMinutes"
    static let storageKey = "localTimeshiftStorageMiB"
    var duration: Duration = .halfHour
    var storage: Storage = .mib512
    var seconds: TimeInterval { TimeInterval(duration.rawValue * 60) }
    var bytes: Int { storage.rawValue * 1024 * 1024 }

    static func load(from defaults: UserDefaults) -> Self {
        let fallback = Self()
        return Self(duration: Duration(rawValue: defaults.integer(forKey: durationKey)) ?? fallback.duration,
                    storage: Storage(rawValue: defaults.integer(forKey: storageKey)) ?? fallback.storage)
    }
}

/// Correlates a confirmed HTSP buffer range (90 kHz) with the local monotonic clock.
struct ServerBufferClock {
    let start: Int64
    let end: Int64
    let uptime: TimeInterval
    init?(start: Int64?, end: Int64?, uptime: TimeInterval) {
        guard let start, let end, start >= 0, end > start else { return nil }
        self.start = start; self.end = end; self.uptime = uptime
    }
    func range(since tuned: TimeInterval) -> ClosedRange<TimeInterval> {
        min(uptime, max(tuned, uptime - Double(end - start) / 90_000))...uptime
    }
    func ticks(at position: TimeInterval) -> Int64 {
        let back = min(Double(end - start), max(0, (uptime - position) * 90_000))
        return max(start, end - Int64(min(back.rounded(), Double(Int64.max).nextDown)))
    }
}

/// A single ticketed TVHeadend subscription feeds VLC and the rewind history.
/// tmpfile unlinks the backing file automatically. Its on-disk size grows with use.
final class TimeshiftBuffer: @unchecked Sendable {
    struct Usage: Equatable {
        let bufferedSeconds: TimeInterval
        let occupiedBytes: Int64
        let durationLimit: TimeInterval
        let storageLimit: Int64
    }

    private let file: UnsafeMutablePointer<FILE>
    private var capacity: Int
    private let duration: TimeInterval
    fileprivate let condition = NSCondition()
    private var end: Int64 = 0
    private var marks: [(time: TimeInterval, offset: Int64)] = []
    private var first = 0
    private var latest: TimeInterval = 0
    private var finished = false
    private var writer = UUID()

    // Old URLSession callbacks may arrive after reconnect. Only the current
    // producer can append packets or close a reused ring.
    func beginWriter() -> UUID {
        condition.lock()
        defer { condition.unlock() }
        writer = UUID()
        finished = false
        return writer
    }
    private var prefix = Data()
    private var packetOrigin: Int64 = 0
    private var transportStream: Bool?
    var isTransportStream: Bool? {
        condition.lock(); defer { condition.unlock() }
        return transportStream
    }

    convenience init?(limits: LocalTimeshiftLimits = .init()) {
        self.init(capacity: limits.bytes, duration: limits.seconds)
    }

    init?(capacity: Int, duration: TimeInterval = LocalTimeshiftLimits().seconds) {
        guard capacity > 0, duration > 0, let file = tmpfile() else { return nil }
        self.file = file
        self.capacity = capacity
        self.duration = duration
    }

    deinit { fclose(file) }

    func append(_ data: Data, at time: TimeInterval = ProcessInfo.processInfo.systemUptime, writer token: UUID? = nil) {
        guard !data.isEmpty else { return }
        condition.lock()
        defer { condition.broadcast(); condition.unlock() }
        guard !finished, token == nil || token == writer else { return }
        if transportStream == nil {
            prefix.append(data.prefix(564 - prefix.count))
            if prefix.count == 564 {
                let sync = (0..<188).first { prefix[$0] == 0x47 && prefix[$0 + 188] == 0x47 && prefix[$0 + 376] == 0x47 }
                transportStream = sync != nil
                packetOrigin = Int64(sync ?? 0)
                // A sequential-only container needs room for VLC's read-ahead.
                if transportStream == false { capacity = min(capacity, 16 * 1_024 * 1_024) }
                prefix.removeAll()
            }
        }
        let count = min(data.count, capacity)
        let start = end + Int64(data.count - count)
        let success = data.withUnsafeBytes { bytes in
            transfer(offset: start, count: count) { index, offset, length in
                pwrite(fileno(file), bytes.baseAddress!.advanced(by: data.count - count + index), length, offset)
            }
        }
        guard success else { finished = true; return }
        latest = time
        if marks.isEmpty || time - marks.last!.time >= 0.25 {
            marks.append((time, start))
        }
        end += Int64(data.count)
        let lowerBound = max(0, end - Int64(capacity))
        while first < marks.count && (marks[first].offset < lowerBound || marks[first].time < time - duration) { first += 1 }
        if first == marks.count { marks.append((time, max(lowerBound, start))) }
        if first >= 256 { marks.removeFirst(first); first = 0 }
    }

    private func transfer(offset: Int64, count: Int, operation: (Int, Int64, Int) -> Int) -> Bool {
        var index = 0
        while index < count {
            let position = (offset + Int64(index)) % Int64(capacity)
            let length = min(count - index, capacity - Int(position))
            let result = operation(index, position, length)
            if result == -1 && errno == EINTR { continue }
            guard result > 0 else { return false }
            index += result
        }
        return true
    }

    var receivedBytes: UInt32 {
        condition.lock(); defer { condition.unlock() }
        return UInt32(truncatingIfNeeded: end)
    }

    var usage: Usage? {
        condition.lock(); defer { condition.unlock() }
        guard transportStream == true, first < marks.count else { return nil }
        // Expiring history advances the read position. The ring file keeps its size until playback stops.
        return Usage(bufferedSeconds: latest - marks[first].time, occupiedBytes: min(end, Int64(capacity)),
                     durationLimit: duration, storageLimit: Int64(capacity))
    }

    var range: ClosedRange<TimeInterval>? {
        condition.lock(); defer { condition.unlock() }
        guard first < marks.count else { return nil }
        return marks[first].time...latest
    }

    func reader(at time: TimeInterval? = nil, paced: Bool = false) -> TimeshiftReader {
        condition.lock(); defer { condition.unlock() }
        let mark = marks[first...].last(where: { $0.time <= (time ?? .infinity) }) ?? marks[first...].first
        return TimeshiftReader(buffer: self, offset: mark?.offset ?? end, time: mark?.time, paced: paced)
    }

    // Called with the buffer locked. Returns marks.count at the live edge.
    private func index(after value: TimeInterval) -> Int {
        var low = first, high = marks.count
        while low < high {
            let mid = low + (high - low) / 2
            if marks[mid].time <= value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// A finite, independent view of the ring. Never wait for new packets or
    /// silently skip to newer data when the writer has overtaken a preview.
    func previewReader(at time: TimeInterval) -> TimeshiftReader? {
        condition.lock(); defer { condition.unlock() }
        guard transportStream == true, first < marks.count, time >= marks[first].time, time <= latest else { return nil }
        // Give the TS demuxer room to find the programme tables and a keyframe.
        let start = min(time - 0.9, latest - 2)
        let mark = marks[max(first, index(after: start) - 1)]
        let stop = index(after: time + 2.5)
        let limit = min(stop < marks.count ? marks[stop].offset : end, mark.offset + 8 * 1024 * 1024)
        guard limit > mark.offset else { return nil }
        return TimeshiftReader(buffer: self, offset: mark.offset, time: mark.time, paced: false, limit: limit)
    }

    // Take one finite snapshot, without pinning the writer or allocating the whole file.
    func exportReader(from start: TimeInterval, until stop: TimeInterval) -> TimeshiftReader? {
        condition.lock()
        defer { condition.unlock() }
        guard transportStream == true, first < marks.count, start >= marks[first].time,
              start <= latest, stop > start else { return nil }
        let mark = marks[index(after: start) - 1]
        let last = index(after: stop)
        let boundary = last < marks.count ? marks[last].offset : end
        let offset = packetOrigin + (max(0, mark.offset - packetOrigin) + 187) / 188 * 188
        let limit = packetOrigin + (boundary - packetOrigin) / 188 * 188
        guard limit > offset else { return nil }
        return TimeshiftReader(buffer: self, offset: offset, time: mark.time, paced: false, limit: limit)
    }

    func finish(writer token: UUID? = nil) {
        condition.lock()
        defer { condition.unlock() }
        guard token == nil || token == writer else { return }
        finished = true
        condition.broadcast()
    }

    fileprivate func read(_ reader: TimeshiftReader, into bytes: UnsafeMutablePointer<UInt8>, count: Int) -> Int {
        condition.lock(); defer { condition.unlock() }
        var limit = end
        while !reader.cancelled {
            if let stop = reader.limit {
                guard first < marks.count, reader.offset >= marks[first].offset else { return -1 }
                limit = stop
                break
            }
            if first < marks.count { reader.offset = max(reader.offset, marks[first].offset) }
            limit = end
            if let time = reader.time, reader.paced {
                // VLC probes ahead. Release historical data at the original rate so
                // its live demuxer cannot discard old pictures while catching up.
                let now = ProcessInfo.processInfo.systemUptime
                if reader.started == nil { reader.started = now }
                let allowed = time + now - reader.started! + 1
                let low = index(after: allowed)
                if low < marks.count {
                    limit = marks[low].offset
                    if reader.offset >= limit {
                        _ = condition.wait(until: Date(timeIntervalSinceNow: min(1, marks[low].time - allowed)))
                        continue
                    }
                }
            }
            if reader.offset < limit || finished { break }
            condition.wait()
        }
        guard !reader.cancelled else { return -1 }
        let count = min(count, Int(limit - reader.offset))
        guard transfer(offset: reader.offset, count: count, operation: { index, offset, length in
            pread(fileno(file), bytes.advanced(by: index), length, offset)
        }) else { return -1 }
        reader.offset += Int64(count)
        return count
    }
}

protocol LiveInputReader: AnyObject, Sendable {
    func read(into bytes: UnsafeMutablePointer<UInt8>, count: Int) -> Int
    func cancel()
}

final class TimeshiftReader: LiveInputReader, @unchecked Sendable {
    let time: TimeInterval?
    private let buffer: TimeshiftBuffer
    fileprivate var offset: Int64
    fileprivate var cancelled = false
    fileprivate let paced: Bool
    fileprivate let limit: Int64?
    fileprivate var started: TimeInterval?
    fileprivate init(buffer: TimeshiftBuffer, offset: Int64, time: TimeInterval?, paced: Bool, limit: Int64? = nil) {
        self.limit = limit
        self.buffer = buffer; self.offset = offset; self.time = time; self.paced = paced
    }

    func read(into bytes: UnsafeMutablePointer<UInt8>, count: Int) -> Int {
        buffer.read(self, into: bytes, count: count)
    }

    func export(to destination: URL) throws {
        guard limit != nil else { throw AppError.message("bufferLost") }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let output = try FileHandle(forWritingTo: temporary)
        do {
            var bytes = Data(count: 188 * 1024)
            while true {
                try Task.checkCancellation()
                let n = bytes.withUnsafeMutableBytes {
                    read(into: $0.baseAddress!.assumingMemoryBound(to: UInt8.self), count: $0.count)
                }
                guard n >= 0 else { throw AppError.message("bufferLost") }
                if n == 0 { break }
                try output.write(contentsOf: bytes.prefix(n))
            }
            try output.close()
        } catch { try? output.close(); throw error }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
    }

    func cancel() {
        buffer.condition.lock(); cancelled = true; buffer.condition.broadcast(); buffer.condition.unlock()
    }
}

final class TimeshiftStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let buffer: TimeshiftBuffer
    private var session: URLSession?

    private let writer: UUID
    init?(url: URL, limits: LocalTimeshiftLimits, reusing ring: TimeshiftBuffer? = nil) {
        guard let buffer = ring ?? TimeshiftBuffer(limits: limits) else { return nil }
        self.buffer = buffer
        writer = buffer.beginWriter()
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        var request = URLRequest(url: url)
        request.setValue(AppInfo.userAgent, forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        session.dataTask(with: request).resume()
    }

    func stop() {
        buffer.finish(writer: writer)
        session?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler((response as? HTTPURLResponse)?.statusCode == 200 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let origin = task.originalRequest?.url
        let target = request.url
        let sameOrigin = origin?.scheme == target?.scheme && origin?.host == target?.host && origin?.port == target?.port
        completionHandler(sameOrigin ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { buffer.append(data, writer: writer) }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        buffer.finish(writer: writer)
        session.finishTasksAndInvalidate()
    }
}
