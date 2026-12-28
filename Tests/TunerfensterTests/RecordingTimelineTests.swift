import XCTest
import AppKit
@testable import Tunerfenster

final class RecordingTimelineTests: XCTestCase {
    func testProgressEndsAtPlayheadAndIsClampedToBar() {
        let bar = NSRect(x: 10, y: 4, width: 200, height: 6)
        XCTAssertEqual(RecordingTimeline.Cell.progressRect(bar: bar, knobCenter: 60).width, 50)
        XCTAssertEqual(RecordingTimeline.Cell.progressRect(bar: bar, knobCenter: 0).width, 0)
        XCTAssertEqual(RecordingTimeline.Cell.progressRect(bar: bar, knobCenter: 300).width, 200)
    }
}

extension RecordingTimelineTests {
    @MainActor private final class SeekTarget: NSObject {
        var positions = [Double]()
        @objc func seek(_ slider: NSSlider) { positions.append(slider.doubleValue) }
    }

    @MainActor private func slider() -> (NSWindow, RecordingScrubSlider) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let slider = RecordingScrubSlider(frame: NSRect(x: 30, y: 10, width: 300, height: 24))
        slider.cell = RecordingTimeline.Cell()
        slider.minValue = 0
        slider.maxValue = 100
        slider.doubleValue = 10
        window.contentView?.addSubview(slider)
        return (window, slider)
    }

    @MainActor private func event(_ type: NSEvent.EventType, x: CGFloat, on slider: NSSlider) -> NSEvent {
        let point = slider.convert(NSPoint(x: x, y: slider.bounds.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                  windowNumber: slider.window!.windowNumber, context: nil,
                                  eventNumber: 1, clickCount: 1, pressure: 1)!
    }

    @MainActor private func source(_ frame: @escaping RecordingPreviewSource.Frame) -> RecordingPreviewSource {
        RecordingPreviewSource(id: UUID()) { frame }
    }

    private func testFrame(width: Int) -> CGImage? {
        let context = CGContext(data: nil, width: width, height: 8, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        return context?.makeImage()
    }

    @MainActor func testDragPreviewsSingleLatestFrameAndSeeksOnceOnRelease() async throws {
        let (window, slider) = slider()
        defer { window.close() }
        let target = SeekTarget()
        slider.target = target
        slider.action = #selector(SeekTarget.seek(_:))
        var editing = [Bool]()
        slider.onEditingChanged = { editing.append($0) }
        let requested = expectation(description: "frame for dragged position")
        var previewPosition: Double?
        slider.source = source { seconds, _ in
            previewPosition = seconds
            requested.fulfill()
            return self.testFrame(width: 8)
        }
        slider.mouseDown(with: event(.leftMouseDown, x: 50, on: slider))
        slider.mouseDragged(with: event(.leftMouseDragged, x: 220, on: slider))
        let draggedPosition = slider.doubleValue
        XCTAssertTrue((70...80).contains(draggedPosition))
        await fulfillment(of: [requested], timeout: 3)
        XCTAssertEqual(try XCTUnwrap(previewPosition), draggedPosition, accuracy: 0.25)
        let bubble = try XCTUnwrap(window.contentView?.subviews.first { $0 !== slider })
        XCTAssertFalse(bubble.isHidden)
        XCTAssertNotNil(bubble.subviews.compactMap { $0 as? NSImageView }.first?.image)
        XCTAssertTrue(target.positions.isEmpty)
        slider.mouseUp(with: event(.leftMouseUp, x: 220, on: slider))
        XCTAssertEqual(target.positions.count, 1)
        XCTAssertEqual(try XCTUnwrap(target.positions.first), draggedPosition, accuracy: 0.001)
        XCTAssertEqual(editing, [true, false])
        XCTAssertNil(bubble.superview)
    }

    @MainActor func testDraggingBackShowsTheCachedFrameWhileAnotherPositionIsDecoding() async throws {
        let (window, slider) = slider()
        defer { window.close() }
        let first = expectation(description: "first frame")
        let second = expectation(description: "seek in flight")
        let reversed = expectation(description: "seek after reversing direction")
        var pending: CheckedContinuation<CGImage?, Never>?
        var opens = 0
        var requests = 0
        slider.source = RecordingPreviewSource(id: UUID()) {
            opens += 1
            return { _, _ in
                requests += 1
                if requests == 1 {
                    first.fulfill()
                    return self.testFrame(width: 8)
                }
                return await withCheckedContinuation {
                    pending = $0
                    (requests == 2 ? second : reversed).fulfill()
                }
            }
        }
        slider.mouseDown(with: event(.leftMouseDown, x: 40, on: slider))
        await fulfillment(of: [first], timeout: 2)
        let bubble = try XCTUnwrap(window.contentView?.subviews.first { $0 !== slider })
        let picture = try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSImageView }.first)
        let time = try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(picture.image?.size.width, 8)

        slider.mouseDragged(with: event(.leftMouseDragged, x: 240, on: slider))
        let laterTime = RecordingTransportView.time(slider.doubleValue)
        await fulfillment(of: [second], timeout: 2)
        XCTAssertEqual(time.stringValue, laterTime)
        slider.mouseDragged(with: event(.leftMouseDragged, x: 40, on: slider))
        XCTAssertEqual(time.stringValue, RecordingTransportView.time(slider.doubleValue))
        slider.mouseDragged(with: event(.leftMouseDragged, x: 42, on: slider))
        pending?.resume(returning: testFrame(width: 16))
        pending = nil
        await fulfillment(of: [reversed], timeout: 2)
        XCTAssertEqual(picture.image?.size.width, 8)

        slider.mouseDragged(with: event(.leftMouseDragged, x: 240, on: slider))
        XCTAssertEqual(picture.image?.size.width, 16)
        XCTAssertEqual(time.stringValue, laterTime)
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(requests, 3)
        slider.mouseUp(with: event(.leftMouseUp, x: 240, on: slider))
        pending?.resume(returning: nil)
        XCTAssertNil(bubble.superview)
    }

    @MainActor func testMissingFrameStillAllowsSeekingAndDismissesPreview() async throws {
        let (window, slider) = slider()
        defer { window.close() }
        let target = SeekTarget()
        slider.target = target
        slider.action = #selector(SeekTarget.seek(_:))
        let requested = expectation(description: "preview attempted")
        slider.source = source { _, _ in requested.fulfill(); return nil }
        slider.mouseDown(with: event(.leftMouseDown, x: 120, on: slider))
        await fulfillment(of: [requested], timeout: 3)
        let bubble = try XCTUnwrap(window.contentView?.subviews.first { $0 !== slider })
        XCTAssertTrue(try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSImageView }.first).isHidden)
        XCTAssertFalse(try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSTextField }.first).stringValue.isEmpty)
        slider.mouseUp(with: event(.leftMouseUp, x: 120, on: slider))
        XCTAssertEqual(target.positions.count, 1)
        XCTAssertNil(bubble.superview)
    }

    @MainActor func testFullScreenRecordingUsesFineTrackAndSeeksOnceOnRelease() throws {
        let (window, slider) = slider()
        defer { window.close() }
        let cell = try XCTUnwrap(slider.cell as? RecordingTimeline.Cell)
        let original = cell.knobRect(flipped: slider.isFlipped)
        let target = SeekTarget()
        slider.target = target
        slider.action = #selector(SeekTarget.seek(_:))
        cell.style = .fullScreenRecording
        cell.commercialBreaks = [CommercialBreak(start: 30, end: 45)]
        slider.source = source { _, _ in nil }
        XCTAssertEqual(cell.fineTrack(flipped: slider.isFlipped).height, 3)
        let knob = cell.knobRect(flipped: slider.isFlipped)
        XCTAssertEqual(knob.width, knob.height)
        XCTAssertEqual(knob.midX, original.midX, accuracy: 0.5)
        slider.mouseDown(with: event(.leftMouseDown, x: 90, on: slider))
        slider.mouseDragged(with: event(.leftMouseDragged, x: 220, on: slider))
        XCTAssertEqual(cell.fineTrack(flipped: slider.isFlipped).height, 4)
        XCTAssertTrue(target.positions.isEmpty)
        slider.mouseUp(with: event(.leftMouseUp, x: 220, on: slider))
        XCTAssertEqual(target.positions.count, 1)
        XCTAssertEqual(cell.fineTrack(flipped: slider.isFlipped).height, 3)
        cell.style = .recording
        XCTAssertEqual(cell.knobRect(flipped: slider.isFlipped).size, original.size)
        XCTAssertEqual(original.size, NSSize(width: 8, height: 18))
    }

    @MainActor func testTimeshiftHoverShowsTimeAndDelayWithoutEditingOrSeeking() throws {
        let (window, slider) = slider()
        defer { window.close() }
        let cell = try XCTUnwrap(slider.cell as? RecordingTimeline.Cell)
        cell.style = .timeshift(programmeStartOffset: 20)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        slider.source = RecordingPreviewSource(id: id, timeshiftStart: start) { nil }
        let track = cell.fineTrack(flipped: slider.isFlipped)
        XCTAssertEqual(track.height, 3)
        let knob = cell.knobRect(flipped: slider.isFlipped)
        let target = SeekTarget()
        slider.target = target
        slider.action = #selector(SeekTarget.seek(_:))
        slider.onEditingChanged = { _ in XCTFail("Hover must not start a seek") }
        slider.onScrub = { _ in XCTFail("Hover must not change playback") }
        slider.mouseMoved(with: event(.mouseMoved, x: track.midX, on: slider))
        let bubble = try XCTUnwrap(window.contentView?.subviews.first { $0 !== slider })
        let labels = bubble.subviews.compactMap { $0 as? NSTextField }
        XCTAssertEqual(labels.map(\.stringValue), [L10n.time(start.addingTimeInterval(50)), "−0:50"])
        XCTAssertEqual(cell.fineTrack(flipped: slider.isFlipped).height, 4)
        XCTAssertEqual(cell.knobRect(flipped: slider.isFlipped), knob)
        slider.mouseMoved(with: event(.mouseMoved, x: slider.bounds.maxX, on: slider))
        XCTAssertEqual(labels.last?.stringValue, "LIVE")
        slider.source = RecordingPreviewSource(id: id, timeshiftStart: start, timeshiftEnd: start.addingTimeInterval(105)) { nil }
        XCTAssertEqual(labels.last?.stringValue, "−0:05")
        slider.mouseExited(with: event(.mouseMoved, x: 0, on: slider))
        XCTAssertNil(bubble.superview)
        XCTAssertEqual(cell.fineTrack(flipped: slider.isFlipped).height, 3)
        XCTAssertEqual(slider.doubleValue, 10)
        XCTAssertFalse(slider.isScrubbing)
        XCTAssertTrue(target.positions.isEmpty)
    }

    @MainActor func testHoverIsLimitedToEnabledTimeshiftAndDoesNotSurviveChannelChanges() throws {
        let (window, slider) = slider()
        defer { window.close() }
        let move = event(.mouseMoved, x: 75, on: slider)
        slider.source = source { _, _ in nil }
        slider.mouseMoved(with: move)
        XCTAssertEqual(window.contentView?.subviews.count, 1)
        (slider.cell as? RecordingTimeline.Cell)?.style = .timeshift(programmeStartOffset: nil)
        slider.source = RecordingPreviewSource(id: UUID(), timeshiftStart: Date()) { nil }
        slider.isEnabled = false
        slider.mouseMoved(with: move)
        XCTAssertEqual(window.contentView?.subviews.count, 1)
        slider.isEnabled = true
        slider.mouseMoved(with: move)
        XCTAssertEqual(window.contentView?.subviews.count, 2)
        slider.source = RecordingPreviewSource(id: UUID(), timeshiftStart: Date()) { nil }
        XCTAssertEqual(window.contentView?.subviews.count, 1)
    }

    @MainActor func testTimeshiftDragFreezesWallClockAndCancelsWithoutSeeking() async throws {
        let (window, slider) = slider()
        defer { window.close() }
        let target = SeekTarget()
        slider.target = target
        slider.action = #selector(SeekTarget.seek(_:))
        (slider.cell as? RecordingTimeline.Cell)?.style = .timeshift(programmeStartOffset: nil)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        var position: Double?
        slider.onScrub = { position = $0 }
        let loaded = expectation(description: "timeshift thumbnail")
        slider.source = RecordingPreviewSource(id: id, timeshiftStart: start) {
            return { _, _ in loaded.fulfill(); return self.testFrame(width: 8) }
        }
        slider.mouseMoved(with: event(.mouseMoved, x: 110, on: slider))
        slider.mouseDown(with: event(.leftMouseDown, x: 150, on: slider))
        XCTAssertEqual(window.contentView?.subviews.count, 2)
        slider.mouseExited(with: event(.mouseMoved, x: 305, on: slider))
        slider.source = RecordingPreviewSource(id: id, timeshiftStart: start.addingTimeInterval(10)) { nil }
        slider.mouseDragged(with: event(.leftMouseDragged, x: 190, on: slider))
        await fulfillment(of: [loaded], timeout: 2)
        let bubble = try XCTUnwrap(window.contentView?.subviews.first { $0 !== slider })
        let label = try XCTUnwrap(bubble.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(try XCTUnwrap(position), slider.doubleValue)
        XCTAssertEqual(label.stringValue, L10n.time(start.addingTimeInterval(slider.doubleValue)))
        XCTAssertNotNil(bubble.subviews.compactMap { $0 as? NSImageView }.first?.image)
        slider.mouseDragged(with: event(.leftMouseDragged, x: 20, on: slider))
        XCTAssertNil(bubble.subviews.compactMap { $0 as? NSImageView }.first?.image)
        slider.cancelScrub()
        XCTAssertTrue(target.positions.isEmpty)
        XCTAssertNil(bubble.superview)
    }

    @MainActor func testReplacingRecordingCancelsDragAndDiscardsPendingSeek() {
        let (window, slider) = slider()
        defer { window.close() }
        let target = SeekTarget()
        slider.target = target
        slider.action = #selector(SeekTarget.seek(_:))
        slider.source = source { _, _ in nil }
        slider.mouseDown(with: event(.leftMouseDown, x: 180, on: slider))
        XCTAssertTrue(slider.isScrubbing)
        slider.source = source { _, _ in nil }
        slider.mouseUp(with: event(.leftMouseUp, x: 240, on: slider))
        XCTAssertFalse(slider.isScrubbing)
        XCTAssertTrue(target.positions.isEmpty)
        XCTAssertEqual(window.contentView?.subviews.count, 1)
    }
}
