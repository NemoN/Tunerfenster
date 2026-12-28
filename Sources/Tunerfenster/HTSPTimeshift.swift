import Foundation

enum TuningFailure: String, Error, Sendable {
    case busy = "tuningNoFreeAdapter"
    case signal = "tuningBadSignal"
    case tuning = "tuningFailed"
    case scrambled = "tuningScrambled"

    init?(_ status: String?) {
        switch status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "nofreeadapter", "no free adapter", "adapter in use by another subscription", "no free tuner": self = .busy
        case "badsignal", "signal quality too poor", "no signal", "no input detected": self = .signal
        case "tuningfailed", "tuning failed": self = .tuning
        case "scrambled", "no descrambler": self = .scrambled
        default: return nil
        }
    }

    init?(message: [String: HTSPValue]) {
        for field in ["subscriptionError", "status", "error"] {
            if let reason = Self(message[field]?.string) { self = reason; return }
        }
        return nil
    }

    static func reported(for service: Service, in subscriptions: [Subscription]) -> Self? {
        guard service.svcname?.isEmpty == false else { return nil }
        let matches = subscriptions.filter { $0.isPreview && $0.service?.hasSuffix("/" + service.path) == true }
        guard matches.count == 1 else { return nil }
        return Self(matches[0].state)
    }
}

struct HTSPChannel: Sendable {
    let name: String
    let endpoint: CommercialEndpoint
    let connection: Connection
    var httpFallback = true
}

/// Only a decoder queue. The rewind history belongs to TVHeadend.
final class HTSPInput: LiveInputReader, @unchecked Sendable {
    private let condition = NSCondition()
    private var bytes = Data()
    private var cursor = 0
    private var cancelled = false

    func append(_ packet: Data) throws {
        condition.lock(); defer { condition.unlock() }
        guard !cancelled else { return }
        guard bytes.count - cursor + packet.count <= 8 * 1_024 * 1_024 else { throw AppError.message("playbackFailed") }
        if cursor == bytes.count || cursor >= 512 * 1_024 { bytes.removeSubrange(0..<cursor); cursor = 0 }
        bytes.append(packet)
        condition.signal()
    }

    func read(into destination: UnsafeMutablePointer<UInt8>, count: Int) -> Int {
        condition.lock(); defer { condition.unlock() }
        while cursor == bytes.count && !cancelled { condition.wait() }
        guard !cancelled else { return -1 }
        let count = min(count, bytes.count - cursor)
        bytes.copyBytes(to: destination, from: cursor..<(cursor + count))
        cursor += count
        return count
    }

    func cancel() { condition.lock(); cancelled = true; condition.broadcast(); condition.unlock() }
}

final class HTSPTimeshift: Sendable {
    enum Buffering: Sendable {
        case live, server, local(TimeshiftBuffer)
    }

    enum Event: Sendable {
        case stream(any LiveInputReader, Buffering, seekConfirmed: Bool)
        case status(delay: TimeInterval, start: Int64?, end: Int64?)
        case seekFailed
        case failed(TuningFailure?)
    }

    private let channel: HTSPChannel
    private let socket: HTSPSocket
    let previews = HTSPPreviewCache()

    init(channel: HTSPChannel) {
        self.channel = channel
        socket = HTSPSocket(endpoint: channel.endpoint, streaming: true)
    }

    func stop() { socket.cancel() }

    func speed(_ value: Int64) { command("subscriptionSpeed", ["speed": .integer(value)]) }
    func seek(to ticks: Int64) { command("subscriptionSkip", ["time": .integer(ticks), "absolute": .integer(1)]) }
    func rewind() { command("subscriptionSkip", ["time": .integer(-30 * 90_000), "absolute": .integer(0)]) }
    func live() { command("subscriptionLive", [:]) }

    private func command(_ method: String, _ fields: [String: HTSPValue]) {
        var request = fields
        request["method"] = .string(method); request["subscriptionId"] = .integer(1)
        socket.sendControl(request)
    }

    func run(timeshift: TimeshiftMode, localLimits: LocalTimeshiftLimits, reusing ring: TimeshiftBuffer? = nil,
             deliver: @escaping @MainActor @Sendable (Event) -> Void) async {
        let timeout = DispatchWorkItem { [socket] in socket.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        let tuningTimeout = DispatchWorkItem { [socket] in socket.cancel() }
        var input: HTSPInput?
        var writer: UUID?
        var localBuffer: TimeshiftBuffer?
        defer { timeout.cancel(); tuningTimeout.cancel(); input?.cancel(); localBuffer?.finish(writer: writer); socket.cancel() }
        do {
            socket.start()
            try await socket.authenticate(channel.connection, recorder: false)
            var request: [String: HTSPValue] = ["method": .string("subscribe"), "channelName": .string(channel.name),
                                                 "subscriptionId": .integer(1), "90khz": .integer(1),
                                                 "weight": .integer(1), "seq": .integer(3)]
            if timeshift.allowsServer { request["timeshiftPeriod"] = .integer(0xffffffff) }
            if let profile = channel.connection.streamingProfile { request["profile"] = .string(profile) }
            try await socket.send(request)
            let reply = try await socket.message()
            if let failure = TuningFailure(message: reply) { throw failure }
            guard reply["seq"]?.integer == 3, reply["error"] == nil, reply["noaccess"] == nil,
                  reply["90khz"]?.integer == 1 else { throw AppError.message("playbackFailed") }
            let serverBuffer = timeshift.allowsServer && (reply["timeshiftPeriod"]?.integer ?? 0) > 0
            let useLocalBuffer = !serverBuffer && timeshift.allowsClient
            if useLocalBuffer && channel.httpFallback { throw AppError.message("playbackFailed") }
            timeout.cancel()
            DispatchQueue.global().asyncAfter(deadline: .now() + 16, execute: tuningTimeout)
            var mux: HTSPTransportStream?
            var previewDelay: TimeInterval? = 0
            var description: [String: HTSPValue]?
            while !Task.isCancelled {
                let message = try await socket.message()
                if message["subscriptionId"]?.integer == 1, message["method"]?.string != "subscriptionSkip",
                   message["method"]?.string != "muxpkt", let failure = TuningFailure(message: message) {
                    throw failure
                }
                if message["error"] != nil && message["method"]?.string != "subscriptionSkip" { throw AppError.message("playbackFailed") }
                guard message["subscriptionId"]?.integer == 1 else { continue }
                switch message["method"]?.string {
                case "subscriptionStart", "subscriptionSkip":
                    if message["error"] != nil { await deliver(.seekFailed); continue }
                    if message["method"]?.string == "subscriptionStart" { description = message }
                    guard let description, let configured = HTSPTransportStream(description) else { throw AppError.message("playbackFailed") }
                    mux = configured
                    input?.cancel()
                    localBuffer?.finish(writer: writer)
                    localBuffer = useLocalBuffer ? (localBuffer ?? ring ?? TimeshiftBuffer(limits: localLimits)) : nil
                    writer = localBuffer?.beginWriter()
                    let confirmed = message["method"]?.string == "subscriptionSkip"
                    if confirmed { previewDelay = nil }
                    if let localBuffer {
                        input = nil
                        await deliver(.stream(localBuffer.reader(), .local(localBuffer), seekConfirmed: confirmed))
                    } else {
                        let next = HTSPInput()
                        input = next
                        await deliver(.stream(next, serverBuffer ? .server : .live, seekConfirmed: confirmed))
                    }
                case "muxpkt":
                    guard let packet = mux?.packet(message) else { continue }
                    if serverBuffer, let previewDelay, let mux {
                        previews.capture(message, mux: mux, at: ProcessInfo.processInfo.systemUptime - previewDelay)
                    }
                    if let localBuffer { localBuffer.append(packet, writer: writer) }
                    else { try input?.append(packet) }
                    tuningTimeout.cancel()
                case "timeshiftStatus":
                    let delay = Double(message["shift"]?.integer ?? 0) / 90_000
                    previewDelay = max(0, delay)
                    await deliver(.status(delay: max(0, delay), start: message["start"]?.integer, end: message["end"]?.integer))
                case "subscriptionStop": throw AppError.message("playbackEnded")
                case "subscriptionStatus" where message["status"] != nil || message["subscriptionError"] != nil:
                    throw AppError.message("playbackFailed")
                default: continue
                }
            }
        } catch { await deliver(.failed(error as? TuningFailure)) }
    }
}
