import XCTest
@testable import Tunerfenster

final class TimeshiftTests: XCTestCase {
    func testLocalLimitsLoadDefaultsAndValidateEachPreferenceIndependently() throws {
        let suite = "LocalTimeshiftLimitsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = LocalTimeshiftLimits.load(from: defaults)
        XCTAssertEqual(initial.seconds, 1800)
        XCTAssertEqual(initial.bytes, 512 * 1024 * 1024)

        defaults.set(120, forKey: LocalTimeshiftLimits.durationKey)
        defaults.set(4096, forKey: LocalTimeshiftLimits.storageKey)
        let saved = LocalTimeshiftLimits.load(from: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(saved.seconds, 7200)
        XCTAssertEqual(saved.bytes, 4 * 1024 * 1024 * 1024)

        defaults.set(-1, forKey: LocalTimeshiftLimits.durationKey)
        XCTAssertEqual(LocalTimeshiftLimits.load(from: defaults), .init(duration: .halfHour, storage: .gib4))
        defaults.set(Int.max, forKey: LocalTimeshiftLimits.storageKey)
        XCTAssertEqual(LocalTimeshiftLimits.load(from: defaults), initial)
    }

    func testConfiguredMacBufferEvictsAtWhicheverLimitIsReachedFirst() throws {
        let limits = LocalTimeshiftLimits(duration: .oneMinute, storage: .mib16)
        let buffer = try XCTUnwrap(TimeshiftBuffer(limits: limits))
        XCTAssertNil(buffer.usage)
        buffer.append(Data(repeating: 0x47, count: 564), at: 0)
        buffer.append(Data([0xAB]), at: 59)
        buffer.append(Data([0xCD]), at: 61)
        XCTAssertEqual(buffer.range, 59...61)
        XCTAssertEqual(buffer.usage, .init(bufferedSeconds: 2, occupiedBytes: 566,
                                           durationLimit: 60, storageLimit: 16 * 1024 * 1024))
        XCTAssertEqual(read(buffer.reader(at: 0), count: 2), [0xAB, 0xCD])

        buffer.append(Data(repeating: 0xEF, count: 16 * 1024 * 1024), at: 62)
        XCTAssertEqual(buffer.range, 62...62)
        XCTAssertEqual(buffer.usage, .init(bufferedSeconds: 0, occupiedBytes: 16 * 1024 * 1024,
                                           durationLimit: 60, storageLimit: 16 * 1024 * 1024))
        XCTAssertEqual(read(buffer.reader(at: 0), count: 2), [0xEF, 0xEF])
    }

    func testLiveOnlyContainerDoesNotReportRewindUsage() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer())
        buffer.append(Data(repeating: 0, count: 564), at: 1)
        XCTAssertEqual(buffer.isTransportStream, false)
        XCTAssertNil(buffer.usage)
    }

    @MainActor func testModePersistsAcrossMonitorsAndDefaultsToBoth() throws {
        let suite = "TimeshiftModeTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TimeshiftMode.load(from: defaults), .both)
        defaults.set("unknown", forKey: TimeshiftMode.preferenceKey)
        let monitor = Monitor(preferences: defaults)
        XCTAssertEqual(monitor.timeshiftMode, .both)
        for mode in TimeshiftMode.allCases {
            monitor.setTimeshiftMode(mode)
            XCTAssertEqual(Monitor(preferences: defaults).timeshiftMode, mode)
        }
    }

    func testModeSelectsAllowedBuffersAndHonoursProfileTransports() {
        let http = StreamingProfile(id: "http", name: "HTTP", http: true, htsp: false)
        let htsp = StreamingProfile(id: "htsp", name: "HTSP", http: false, htsp: true)
        let dual = StreamingProfile(id: "dual", name: "Dual", http: true, htsp: true)
        for mode in TimeshiftMode.allCases {
            let wantsServer = mode == .server || mode == .both
            XCTAssertEqual(mode.allowsServer, wantsServer)
            XCTAssertEqual(mode.allowsClient, mode == .client || mode == .both)
            XCTAssertEqual(mode.prefersHTSP(profile: nil), wantsServer)
            XCTAssertEqual(mode.prefersHTSP(profile: dual), wantsServer)
            XCTAssertTrue(mode.prefersHTSP(profile: htsp))
            XCTAssertFalse(mode.prefersHTSP(profile: http))
        }
    }

    private func read(_ reader: TimeshiftReader, count: Int) -> [UInt8] {
        var bytes = Array(repeating: UInt8(0), count: count)
        let result = reader.read(into: &bytes, count: count)
        return Array(bytes.prefix(max(0, result)))
    }

    func testHTSPRepackagesTimedVideoAndDVBSubtitlesForVLC() throws {
        let streams: HTSPValue = .list([
            .map(["type": .string("H264"), "index": .integer(7)]),
            .map(["type": .string("DVBSUB"), "index": .integer(8), "language": .string("deu")])
        ])
        var mux = try XCTUnwrap(HTSPTransportStream(["streams": streams]))
        let payload = Data(repeating: 0x11, count: 350)
        let video = try XCTUnwrap(mux.packet(["stream": .integer(7), "pts": .integer(95_000),
                                              "dts": .integer(90_000), "payload": .binary(payload)]))
        let pids = stride(from: 0, to: video.count, by: 188).map { offset in
            XCTAssertEqual(video[offset], 0x47)
            return Int(video[offset + 1] & 0x1f) << 8 | Int(video[offset + 2])
        }
        XCTAssertEqual(pids, [0, 0x100, 0x101, 0x101, 0x101])
        let first = 2 * 188
        XCTAssertEqual(video[first + 5] & 0x10, 0x10) // PCR on the video PID
        let pes = first + 5 + Int(video[first + 4])
        XCTAssertEqual(Array(video[pes..<(pes + 4)]), [0, 0, 1, 0xe0])
        XCTAssertEqual(video[pes + 7], 0xc0) // PTS and DTS
        let subtitle = try XCTUnwrap(mux.packet(["stream": .integer(8), "pts": .integer(96_000),
                                                 "payload": .binary(Data([0x0f, 0x10]))]))
        XCTAssertEqual(Array(subtitle.suffix(5)), [0x20, 0x00, 0x0f, 0x10, 0xff])
        XCTAssertNil(HTSPTransportStream(["streams": .list([.map(["type": .string("unknown"), "index": .integer(1)])])]))
    }

    func testHTSPSubscriptionAcceptsRepeatedPerTrackMetadata() throws {
        let event = try HTSPCodec.encode(["method": .string("subscriptionStart"), "meta": .binary(Data([1]))]).dropFirst(4)
        let extra = try HTSPCodec.encode(["meta": .binary(Data([2]))]).dropFirst(4)
        let data = Data(event) + extra
        XCTAssertEqual(try HTSPCodec.decode(data, streaming: true)["method"]?.string, "subscriptionStart")
        XCTAssertThrowsError(try HTSPCodec.decode(data))
    }

    func testRewindAndLiveReadersShareHistoryAcrossFileWrap() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer(capacity: 9))
        let original = buffer.reader()
        buffer.append(Data([0, 1, 2, 3]), at: 1)
        XCTAssertEqual(read(original, count: 4), [0, 1, 2, 3])
        buffer.append(Data([4, 5, 6, 7]), at: 2)
        buffer.append(Data([8, 9, 10, 11]), at: 3)
        XCTAssertEqual(buffer.range, 2...3)
        XCTAssertEqual(read(buffer.reader(at: -1), count: 8), Array(4...11))
        XCTAssertEqual(read(buffer.reader(at: 3), count: 8), Array(8...11))
        XCTAssertEqual(read(original, count: 8), Array(4...11))
    }

    private func transportPacket(_ value: UInt8) -> Data {
        Data([0x47]) + Data(repeating: value, count: 187)
    }

    func testPreviewReadsAcrossWrapStopsAtOriginalEdgeAndLeavesPlaybackAlone() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer(capacity: 6 * 188))
        for i in 0...7 { buffer.append(transportPacket(UInt8(i)), at: Double(i)) }
        let live = buffer.reader(at: 7)
        let preview = try XCTUnwrap(buffer.previewReader(at: 7))
        buffer.append(transportPacket(8), at: 8)
        XCTAssertEqual(read(preview, count: 6 * 188), Array(transportPacket(5) + transportPacket(6) + transportPacket(7)))
        XCTAssertTrue(read(preview, count: 188).isEmpty)
        XCTAssertEqual(read(live, count: 2 * 188), Array(transportPacket(7) + transportPacket(8)))
        XCTAssertEqual(buffer.range, 3...8)
    }

    func testPreviewRejectsExpiredAndUnsupportedDataAndDoesNotFollowTheWriter() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer(capacity: 3 * 188))
        XCTAssertNil(buffer.previewReader(at: 0))
        for i in 0...2 { buffer.append(transportPacket(UInt8(i)), at: Double(i)) }
        let reader = try XCTUnwrap(buffer.previewReader(at: 0))
        buffer.append(transportPacket(3), at: 3)
        var byte: UInt8 = 0
        XCTAssertEqual(reader.read(into: &byte, count: 1), -1)
        XCTAssertNil(buffer.previewReader(at: 0))
        XCTAssertNil(buffer.previewReader(at: 4))
        XCTAssertNil(buffer.previewReader(at: .nan))
        let sequential = try XCTUnwrap(TimeshiftBuffer(capacity: 600))
        sequential.append(Data(repeating: 1, count: 600), at: 1)
        XCTAssertNil(sequential.previewReader(at: 1))
    }

    func testServerPreviewUsesOnlyNearbyVideoKeyframesAndNeverChangesLiveMux() throws {
        var live = try XCTUnwrap(HTSPTransportStream(["streams": .list([
            .map(["type": .string("H264"), "index": .integer(1)]),
            .map(["type": .string("AAC"), "index": .integer(2)])
        ])]))
        let cache = HTSPPreviewCache(byteLimit: 10)
        var frame: [String: HTSPValue] = ["stream": .integer(1), "frametype": .integer(80),
                                         "pts": .integer(90_000), "payload": .binary(Data(repeating: 5, count: 8))]
        cache.capture(frame, mux: live, at: 0)
        XCTAssertNil(cache.reader(at: 0))
        frame["frametype"] = .integer(73)
        frame["stream"] = .integer(2)
        cache.capture(frame, mux: live, at: 0)
        XCTAssertNil(cache.reader(at: 0))
        frame["stream"] = .integer(1)
        var reference = live
        cache.capture(frame, mux: live, at: 1)
        let preview = try XCTUnwrap(cache.reader(at: 1.5))
        var bytes = [UInt8](repeating: 0, count: 564)
        XCTAssertEqual(preview.read(into: &bytes, count: 564), 564)
        XCTAssertEqual([bytes[0], bytes[188], bytes[376]], [0x47, 0x47, 0x47])
        XCTAssertEqual(Array(bytes.suffix(8)), Array(repeating: 5, count: 8))
        XCTAssertEqual(live.packet(frame), reference.packet(frame))
        XCTAssertNil(cache.reader(at: 5))
        cache.capture(frame, mux: live, at: 9)
        XCTAssertNil(cache.reader(at: 1))
        XCTAssertNotNil(cache.reader(at: 9))
        preview.cancel()
        XCTAssertEqual(preview.read(into: &bytes, count: 564), -1)
    }

    func testPauseBeyondHistoryResumesFromOldestAvailableData() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer(capacity: 12, duration: 2))
        buffer.append(Data([1, 2]), at: 1)
        let paused = buffer.reader()
        buffer.append(Data([3, 4]), at: 5)
        XCTAssertEqual(read(paused, count: 2), [3, 4])
        buffer.append(Data(0..<15), at: 6)
        XCTAssertEqual(read(buffer.reader(at: 1), count: 12), Array(3..<15))
        XCTAssertEqual(buffer.range, 6...6)
    }

    func testCancellingPlaybackWakesItsReaderAndCaptureContinues() throws {
        let buffer = try XCTUnwrap(TimeshiftBuffer(capacity: 12))
        let first = buffer.reader()
        let returned = expectation(description: "VLC read exits on stop")
        DispatchQueue.global().async {
            var byte: UInt8 = 0
            XCTAssertEqual(first.read(into: &byte, count: 1), -1)
            returned.fulfill()
        }
        first.cancel()
        wait(for: [returned], timeout: 1)
        let replay = buffer.reader()
        buffer.append(Data([22]), at: 1)
        buffer.finish()
        XCTAssertEqual(read(replay, count: 4), [22])
        XCTAssertTrue(read(replay, count: 4).isEmpty)
    }
}
