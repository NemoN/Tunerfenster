import AppKit
import XCTest
@testable import Tunerfenster

@MainActor
final class ChannelNumberEntryTests: XCTestCase {
    private func key(_ text: String, code: UInt16 = 0, window: Int = 0,
                     modifiers: NSEvent.ModifierFlags = [], repeated: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                         windowNumber: window, context: nil, characters: text, charactersIgnoringModifiers: text,
                         isARepeat: repeated, keyCode: code)!
    }

    func testSubchannelAcceptsBothDecimalKeysAndWaitsForEnter() {
        let entry = ChannelNumberEntry(delay: .seconds(1))
        var selections = [Double]()
        func select(_ number: Double) -> ChannelNumberMatch? { selections.append(number); return nil }
        for separator in [",", "."] {
            for digit in ["1", "2", separator, "5"] {
                XCTAssertTrue(entry.handleChannel(key(digit, modifiers: .numericPad), select: select))
            }
            XCTAssertEqual(entry.label, "12.5")
            XCTAssertTrue(entry.handleChannel(key("\u{3}", code: 76), select: select))
            XCTAssertNil(entry.label)
        }
        XCTAssertEqual(selections, [12.5, 12.5])
    }

    func testTimeoutTunesOnlyTheWholeNumber() async throws {
        let entry = ChannelNumberEntry(delay: .milliseconds(50))
        var selections = [Int]()
        let selected = expectation(description: "Channel selected")
        for digit in ["1", "2", "3"] {
            XCTAssertTrue(entry.handle(key(digit)) { number in
                selections.append(number)
                selected.fulfill()
                return nil
            })
        }
        XCTAssertEqual(entry.label, "123")
        XCTAssertTrue(selections.isEmpty)
        await fulfillment(of: [selected], timeout: 1)
        XCTAssertEqual(selections, [123])
        XCTAssertNil(entry.label)
    }

    func testKeypadEnterZeroesAndCancellation() async throws {
        let entry = ChannelNumberEntry(delay: .milliseconds(40))
        var selections = [Int]()
        func select(_ number: Int) -> ChannelNumberMatch? { selections.append(number); return .unavailable }
        XCTAssertFalse(entry.handle(key("0"), select: select))
        for digit in ["1", "0", "0"] {
            XCTAssertTrue(entry.handle(key(digit, modifiers: .numericPad), select: select))
        }
        XCTAssertTrue(entry.handle(key("0", repeated: true), select: select))
        XCTAssertTrue(entry.handle(key("\u{3}", code: 76), select: select))
        XCTAssertEqual(selections, [100])
        XCTAssertEqual(entry.label, L10n.text("channelNumberUnavailable", "100"))
        XCTAssertTrue(entry.handle(key("3"), select: select))
        XCTAssertTrue(entry.handle(key("\u{1B}", code: 53), select: select))
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(selections, [100])
        XCTAssertNil(entry.label)
    }

    func testExactPlayableChannelMatch() {
        let channel = Channel(uuid: "target", name: "Example", number: 123)
        let others = [Channel(uuid: "short", name: "Prefix", number: 12),
                      Channel(uuid: "fraction", name: "Subchannel", number: 123.1),
                      Channel(uuid: "disabled", name: "Hidden", enabled: false, number: 123),
                      Channel(uuid: "missing", name: "Unavailable", number: 123)]
        func match(_ channels: [Channel]) -> ChannelNumberMatch {
            ChannelNumberMatch.find(123, in: channels) { $0.uuid != "missing" }
        }
        XCTAssertEqual(match(others), .unavailable)
        XCTAssertEqual(match(others + [channel]), .channel(channel))
        XCTAssertEqual(match([channel, Channel(uuid: "duplicate", name: "Another channel", number: 123)]), .ambiguous)
    }

    func testWindowRoutesStandaloneZeroAndLeavesOtherContextsAlone() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let controller = PlaybackWindow(), monitor = Monitor()
        defer { controller.detach(); window.close(); monitor.shutdown() }
        monitor.setViewingMode(.tv)
        monitor.connected = true
        controller.attach(window)
        controller.numberMonitor = monitor
        controller.focused = true
        var previous = 0
        controller.previousChannel = { previous += 1; return true }
        let one = key("1", window: window.windowNumber)
        let zero = key("0", window: window.windowNumber)
        XCTAssertNil(controller.handle(zero, keyWindow: window))
        XCTAssertEqual(previous, 1)
        XCTAssertNil(controller.handle(one, keyWindow: window))
        XCTAssertNil(controller.handle(zero, keyWindow: window))
        XCTAssertEqual(controller.channelNumberEntry.label, "10")
        XCTAssertEqual(previous, 1)
        controller.panelOpened()
        XCTAssertNil(controller.channelNumberEntry.label)
        XCTAssertNotNil(controller.handle(one, keyWindow: window))
        controller.panelClosed()
        XCTAssertNotNil(controller.handle(one, keyWindow: nil))
        XCTAssertNotNil(controller.handle(key("1", window: window.windowNumber, modifiers: .command), keyWindow: window))
        let editor = NSTextView()
        window.contentView = editor
        window.makeFirstResponder(editor)
        XCTAssertNotNil(controller.handle(one, keyWindow: window))
        window.makeFirstResponder(nil)
        monitor.setViewingMode(.epg)
        XCTAssertNotNil(controller.handle(one, keyWindow: window))
    }
}
