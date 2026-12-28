import Foundation

/// HTSP supplies one elementary-stream access unit per muxpkt. Wrap those
/// units in single-program MPEG-TS for VLC without decoding or transcoding.
struct HTSPTransportStream {
    struct Track {
        let pid: Int
        let type: UInt8
        let isDVBSubtitle: Bool
        let isTeletext: Bool
        let streamID: UInt8
        let descriptors: [UInt8]
    }

    private let tracks: [Int64: Track]
    private let clockPID: Int
    private var continuity = [Int: UInt8]()
    private var lastTables: Int64?

    init?(_ message: [String: HTSPValue]) {
        guard case .list(let streams) = message["streams"], streams.count <= 64 else { return nil }
        var tracks = [Int64: Track]()
        for stream in streams {
            guard case .map(let fields) = stream, let index = fields["index"]?.integer, tracks[index] == nil,
                  let name = fields["type"]?.string else { return nil }
            let language = Array((fields["language"]?.string ?? "und").utf8.prefix(3))
            let lang = language.count == 3 ? language : Array("und".utf8)
            var descriptors: [UInt8] = []
            let type: UInt8, id: UInt8
            switch name {
            case "H264": (type, id) = (0x1b, 0xe0)
            case "HEVC": (type, id) = (0x24, 0xe0)
            case "MPEG2VIDEO": (type, id) = (0x02, 0xe0)
            case "MPEG2AUDIO", "MP2": (type, id) = (0x04, 0xc0)
            case "AAC": (type, id) = (0x0f, 0xc0)
            case "AC3": (type, id) = (0x06, 0xbd); descriptors = [0x6a, 1, 0]
            case "EAC3": (type, id) = (0x06, 0xbd); descriptors = [0x7a, 1, 0]
            case "TELETEXT":
                (type, id) = (0x06, 0xbd); descriptors = [0x56, 5] + lang + [0x09, 0x00]
            case "DVBSUB":
                (type, id) = (0x06, 0xbd)
                let composition = Int(fields["composition_id"]?.integer ?? 1)
                let ancillary = Int(fields["ancillary_id"]?.integer ?? 1)
                descriptors = [0x59, 8] + lang + [UInt8(truncatingIfNeeded: fields["subtitling_type"]?.integer ?? 0x10)]
                descriptors += Self.word(composition) + Self.word(ancillary)
            default: return nil // Keep all original tracks via the HTTP pass profile.
            }
            if id == 0xc0 || name == "AC3" || name == "EAC3" {
                descriptors += [0x0a, 4] + lang + [UInt8(truncatingIfNeeded: fields["audio_type"]?.integer ?? 0)]
            }
            tracks[index] = Track(pid: 0x101 + tracks.count, type: type, isDVBSubtitle: name == "DVBSUB", isTeletext: name == "TELETEXT", streamID: id, descriptors: descriptors)
        }
        let ordered = tracks.values.sorted { $0.pid < $1.pid }
        guard let clock = ordered.first(where: { $0.streamID == 0xe0 }) ?? ordered.first else { return nil }
        self.tracks = tracks
        clockPID = clock.pid
    }

    private static func word(_ n: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)] }

    private static func section(_ table: UInt8, _ body: [UInt8]) -> Data {
        var bytes = [table] + word(0xb000 | (body.count + 4)) + body
        var crc = UInt32.max
        for byte in bytes {
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 { crc = crc & 0x80000000 == 0 ? crc << 1 : (crc << 1) ^ 0x04c11db7 }
        }
        bytes += (0..<4).reversed().map { UInt8(truncatingIfNeeded: crc >> ($0 * 8)) }
        return Data([0] + bytes)
    }

    private mutating func tables(into output: inout Data) {
        let program: [UInt8] = [0, 1, 0xc1, 0, 0]
        packets(Self.section(0, program + [0, 1, 0xe1, 0]), pid: 0, into: &output)
        var pmt = program + Self.word(0xe000 | clockPID) + [0xf0, 0]
        for track in tracks.values.sorted(by: { $0.pid < $1.pid }) {
            pmt += [track.type] + Self.word(0xe000 | track.pid) + Self.word(0xf000 | track.descriptors.count) + track.descriptors
        }
        packets(Self.section(2, pmt), pid: 0x100, into: &output)
    }

    private static func timestamp(_ n: Int64, prefix: UInt8) -> [UInt8] {
        let v = UInt64(bitPattern: n) & 0x1ffffffff
        return [prefix << 4 | UInt8(v >> 29 & 0xe) | 1, UInt8(truncatingIfNeeded: v >> 22),
                UInt8(truncatingIfNeeded: v >> 14) | 1, UInt8(truncatingIfNeeded: v >> 7),
                UInt8(truncatingIfNeeded: v << 1) | 1]
    }

    /// Keep a single video track and start fresh tables and continuity counters.
    /// This mux is independent of the live audio, video and subtitle tracks.
    func previewMux(for index: Int64) -> Self? {
        guard let track = tracks[index], track.streamID == 0xe0 else { return nil }
        return Self(index: index, video: track)
    }

    private init(index: Int64, video: Track) {
        tracks = [index: video]
        clockPID = video.pid
    }

    mutating func packet(_ message: [String: HTSPValue]) -> Data? {
        guard let index = message["stream"]?.integer, let track = tracks[index],
              case .binary(let payload) = message["payload"], !payload.isEmpty else { return nil }
        let pts = message["pts"]?.integer ?? message["dts"]?.integer
        let dts = message["dts"]?.integer ?? pts
        var output = Data()
        if lastTables == nil || dts.map({ $0 < lastTables! || $0 &- lastTables! >= 22_500 }) == true {
            tables(into: &output); lastTables = dts
        }
        let both = pts != dts
        var times = pts.map { Self.timestamp($0, prefix: both ? 3 : 2) } ?? []
        if both, let dts { times += Self.timestamp(dts, prefix: 1) }
        let flags: UInt8 = times.isEmpty ? 0 : (both ? 0xc0 : 0x80)
        if track.isTeletext { times += Array(repeating: 0xff, count: 36 - times.count) }
        let length = 3 + times.count + payload.count + (track.isDVBSubtitle ? 3 : 0)
        var pes = Data([0, 0, 1, track.streamID] + Self.word(length > 65535 || track.streamID == 0xe0 ? 0 : length))
        pes.append(contentsOf: [track.streamID == 0xbd ? 0x84 : 0x80, flags, UInt8(times.count)] + times)
        if track.isDVBSubtitle { pes.append(contentsOf: [0x20, 0]) }
        pes.append(payload)
        if track.isDVBSubtitle { pes.append(0xff) }
        packets(pes, pid: track.pid, clock: track.pid == clockPID ? dts : nil, into: &output)
        return output
    }

    private mutating func packets(_ bytes: Data, pid: Int, clock: Int64? = nil, into output: inout Data) {
        var offset = 0, counter = continuity[pid] ?? 0
        while offset < bytes.count {
            let pcr = offset == 0 ? clock : nil
            let count = min(pcr == nil ? 184 : 176, bytes.count - offset)
            let padding = 184 - count
            output.append(contentsOf: [0x47, UInt8(pid >> 8) | (offset == 0 ? 0x40 : 0), UInt8(truncatingIfNeeded: pid),
                                       (padding > 0 ? 0x30 : 0x10) | counter])
            if padding > 0 {
                output.append(UInt8(padding - 1))
                if padding >= 2 {
                    output.append(pcr == nil ? 0 : 0x10)
                    if let pcr {
                        let base = UInt64(bitPattern: pcr &- 9_000) & 0x1ffffffff
                        output.append(contentsOf: [UInt8(truncatingIfNeeded: base >> 25), UInt8(truncatingIfNeeded: base >> 17),
                                                   UInt8(truncatingIfNeeded: base >> 9), UInt8(truncatingIfNeeded: base >> 1),
                                                   UInt8(truncatingIfNeeded: base << 7) | 0x7e, 0])
                    }
                    output.append(Data(repeating: 0xff, count: padding - (pcr == nil ? 2 : 8)))
                }
            }
            output.append(bytes[offset..<(offset + count)])
            offset += count; counter = (counter + 1) & 15
        }
        continuity[pid] = counter
    }
}
