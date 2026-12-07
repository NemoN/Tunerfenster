import Foundation
import XCTest
@testable import Tunerfenster

final class GatewayHLSTests: XCTestCase {
    func testTransportJoinKeepsIndependentPIDCountersAndTimestampPayload() throws {
        func packet(_ pid: UInt8, _ control: UInt8) -> Data {
            var bytes = Data(repeating: 0x55, count: 188)
            bytes.replaceSubrange(0..<4, with: [0x47, 0x01, pid, control])
            return bytes
        }
        var join = TransportContinuity()
        var first = packet(0, 0x1f) + packet(1, 0x17)
        try join.join(&first)
        var second = packet(1, 0x20) + packet(0, 0x17) + packet(1, 0x11) + packet(0, 0x18)
        try join.join(&second)
        XCTAssertEqual(second, packet(1, 0x27) + packet(0, 0x10) + packet(1, 0x18) + packet(0, 0x11))
        var invalid = Data(repeating: 0, count: 188)
        XCTAssertThrowsError(try join.join(&invalid))
    }

    func testTransferCountsSegmentsAndRateExpiresWhenDownloadsStop() {
        var meter = GatewayHLS.Transfer()
        let start = ProcessInfo.processInfo.systemUptime
        meter.record(150_000, at: start + 8)
        meter.record(300_000, at: start + 10)
        XCTAssertEqual(meter.bytes, 450_000)
        XCTAssertEqual(meter.megabits(at: start + 12), 0.6, accuracy: 0.00001)
        XCTAssertEqual(meter.megabits(at: start + 14), 0.4, accuracy: 0.00001)
        XCTAssertEqual(meter.megabits(at: start + 17), 0)
    }

    func testInputWaitsForStartupBufferAndPacesTheFirstRead() throws {
        let input = GatewaySegmentInput()
        defer { input.cancel() }
        let data = Data(repeating: 0x55, count: 188 * 12)
        try input.append(data, duration: 2)
        try input.append(data, duration: 2)
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var bytes = [UInt8](repeating: 0, count: data.count)
            started.signal()
            let count = input.read(into: &bytes, count: data.count)
            XCTAssertGreaterThan(count, 0)
            XCTAssertLessThan(count, data.count)
            finished.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(finished.wait(timeout: .now() + 0.05), .timedOut)
        try input.append(data, duration: 2)
        XCTAssertEqual(finished.wait(timeout: .now() + 2), .success)
    }

    func testCancellationUnblocksAnEmptyInput() {
        let input = GatewaySegmentInput()
        let finished = expectation(description: "VLC read returns")
        DispatchQueue.global().async {
            var byte: UInt8 = 0
            XCTAssertEqual(input.read(into: &byte, count: 1), -1)
            finished.fulfill()
        }
        input.cancel()
        wait(for: [finished], timeout: 2)
    }
}
