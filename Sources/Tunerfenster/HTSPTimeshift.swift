import Foundation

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
        case failed
    }

    private let channel: HTSPChannel
    private let socket: HTSPSocket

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

    func run(timeshift: TimeshiftMode, localLimits: LocalTimeshiftLimits,
             deliver: @escaping @MainActor @Sendable (Event) -> Void) async {
        let timeout = DispatchWorkItem { [socket] in socket.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        let tuningTimeout = DispatchWorkItem { [socket] in socket.cancel() }
        var input: HTSPInput?
        var localBuffer: TimeshiftBuffer?
        defer { timeout.cancel(); tuningTimeout.cancel(); input?.cancel(); localBuffer?.finish(); socket.cancel() }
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
            guard reply["seq"]?.integer == 3, reply["error"] == nil, reply["noaccess"] == nil,
                  reply["90khz"]?.integer == 1 else { throw AppError.message("playbackFailed") }
            let serverBuffer = timeshift.allowsServer && (reply["timeshiftPeriod"]?.integer ?? 0) > 0
            let useLocalBuffer = !serverBuffer && timeshift.allowsClient
            if useLocalBuffer && channel.httpFallback { throw AppError.message("playbackFailed") }
            timeout.cancel()
            DispatchQueue.global().asyncAfter(deadline: .now() + 16, execute: tuningTimeout)
            var mux: HTSPTransportStream?
            var description: [String: HTSPValue]?
            while !Task.isCancelled {
                let message = try await socket.message()
                if message["error"] != nil && message["method"]?.string != "subscriptionSkip" { throw AppError.message("playbackFailed") }
                guard message["subscriptionId"]?.integer == 1 else { continue }
                switch message["method"]?.string {
                case "subscriptionStart", "subscriptionSkip":
                    if message["error"] != nil { await deliver(.seekFailed); continue }
                    if message["method"]?.string == "subscriptionStart" { description = message }
                    guard let description, let configured = HTSPTransportStream(description) else { throw AppError.message("playbackFailed") }
                    mux = configured
                    input?.cancel()
                    localBuffer?.finish()
                    localBuffer = useLocalBuffer ? TimeshiftBuffer(limits: localLimits) : nil
                    let confirmed = message["method"]?.string == "subscriptionSkip"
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
                    if let localBuffer { localBuffer.append(packet) }
                    else { try input?.append(packet) }
                    tuningTimeout.cancel()
                case "timeshiftStatus":
                    let delay = Double(message["shift"]?.integer ?? 0) / 90_000
                    await deliver(.status(delay: max(0, delay), start: message["start"]?.integer, end: message["end"]?.integer))
                case "subscriptionStop": throw AppError.message("playbackEnded")
                case "subscriptionStatus" where message["status"] != nil || message["subscriptionError"] != nil:
                    throw AppError.message("playbackFailed")
                default: continue
                }
            }
        } catch { await deliver(.failed) }
    }
}
