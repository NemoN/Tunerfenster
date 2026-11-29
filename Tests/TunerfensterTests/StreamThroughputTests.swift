import XCTest
@testable import Tunerfenster

final class StreamThroughputTests: XCTestCase {
    private typealias Counter = StreamThroughputSampler.Counter

    func testAddsStreamsAndHandlesStartsAndStops() {
        var sampler = StreamThroughputSampler()
        let first = UUID(), second = UUID(), replacement = UUID()
        XCTAssertEqual(sampler.update([first: Counter(bytes: 100, time: 10), second: Counter(bytes: 200, time: 10)]), 0)
        XCTAssertEqual(sampler.update([first: Counter(bytes: 1_000_100, time: 12), second: Counter(bytes: 500_200, time: 12)]), 6, accuracy: 0.0001)
        XCTAssertEqual(sampler.update([first: Counter(bytes: 1_500_100, time: 13), replacement: Counter(bytes: 40, time: 13)]), 4, accuracy: 0.0001)
        XCTAssertEqual(sampler.update([:]), 0)
    }

    func testCounterWrapAndZeroTime() {
        var sampler = StreamThroughputSampler()
        let stream = UUID()
        _ = sampler.update([stream: Counter(bytes: UInt32.max - 99, time: 1)])
        XCTAssertEqual(sampler.update([stream: Counter(bytes: 100, time: 2)]), 0.0016, accuracy: 0.000001)
        XCTAssertEqual(sampler.update([stream: Counter(bytes: 100, time: 2)]), 0)
    }

    func testStalledStreamDoesNotInterruptOtherStreams() {
        var sampler = StreamThroughputSampler()
        let first = UUID(), second = UUID()
        let stalled = Counter(bytes: 100, time: 1)
        _ = sampler.update([first: stalled, second: Counter(bytes: 200, time: 1)])

        XCTAssertEqual(sampler.update([first: stalled, second: Counter(bytes: 500_200, time: 2)]), 4, accuracy: 0.0001)
        XCTAssertEqual(sampler.update([first: Counter(bytes: 1_000_100, time: 3), second: Counter(bytes: 1_000_200, time: 3)]), 8, accuracy: 0.0001)
    }
}
