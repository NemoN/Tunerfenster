import AppKit
import XCTest
@testable import Tunerfenster

final class TeletextTests: XCTestCase {
    func testThreeDigitsRequestOnePageAndStartANewEntry() {
        var navigation = TeletextNavigation()
        XCTAssertNil(navigation.enter(0))
        XCTAssertNil(navigation.enter(9))
        XCTAssertEqual(navigation.entry, "–––")
        XCTAssertNil(navigation.enter(2))
        XCTAssertEqual(navigation.entry, "2––")
        XCTAssertNil(navigation.enter(0))
        XCTAssertEqual(navigation.entry, "20–")
        XCTAssertEqual(navigation.enter(0), 200)
        XCTAssertEqual(navigation.entry, "–––")
        XCTAssertNil(navigation.enter(8))
        navigation.clearEntry()
        XCTAssertNil(navigation.enter(1))
        XCTAssertNil(navigation.enter(0))
        XCTAssertEqual(navigation.enter(0), 100)
    }

    func testTopRowAndKeypadGiveTheSameDigit() {
        XCTAssertEqual(TeletextInput(keyCode: 19, characters: "2"), .digit(2))
        XCTAssertEqual(TeletextInput(keyCode: 84, characters: "2"), .digit(2))
        XCTAssertNil(TeletextInput(keyCode: 0, characters: "a"))
    }

    func testOpeningAndClosingRestoresSubtitleAndKeepsSamePageWhenChangingOpacity() {
        for original: Int32 in [-1, 23] {
            let selection = TeletextDecoder.SubtitleSelection(track: original, page: 777)
            var commands = [Int32](), restored = [TeletextDecoder.SubtitleSelection](), opacities = [Bool]()
            var uncropped = 0
            let decoder = TeletextDecoder(queue: .main, readSubtitle: { selection }, select: { commands.append($0) },
                applyOpacity: { opacities.append($0); return true }, clearCrop: { uncropped += 1 },
                restoreSubtitle: { restored.append($0) })
            decoder.open()
            decoder.open()
            decoder.navigate(200)
            decoder.setOpaque(false)
            decoder.navigate(TeletextLink.blue.key)
            decoder.setOpaque(true)
            decoder.close()
            decoder.close()
            XCTAssertEqual(commands, [100, 200, 0x62 << 16, 0])
            XCTAssertEqual(opacities, [true, false, true])
            XCTAssertEqual(restored, [selection])
            XCTAssertEqual(uncropped, 1)
        }
    }

    func testClosedDecoderDropsCommandsWaitingForTheOldStream() {
        var ready = false, commands = [Int32]()
        let decoder = TeletextDecoder(queue: .main, readSubtitle: { .init(track: -1, page: 100) }, select: { commands.append($0) },
            applyOpacity: { _ in ready }, clearCrop: {}, restoreSubtitle: { _ in })
        decoder.open()
        decoder.navigate(299)
        decoder.close()
        ready = true
        decoder.open()
        decoder.navigate(200)
        XCTAssertEqual(commands, [100, 0, 100, 200])
        decoder.close()
    }

    @MainActor private final class Target: LiveTeletextTarget {
        var teletext: TeletextNavigation? = TeletextNavigation()
        func teletextDigit(_ digit: UInt8) { _ = teletext?.enter(digit) }
        func closeTeletext() { teletext = nil }
    }

    @MainActor func testChangingPlayerDuringEntryClosesThePreviousSession() {
        let old = Target(), new = Target(), window = PlaybackWindow()
        window.setLivePlayback(old)
        old.teletextDigit(2)
        window.setLivePlayback(old)
        XCTAssertEqual(old.teletext?.entry, "2––")
        window.setLivePlayback(new)
        XCTAssertNil(old.teletext)
        XCTAssertEqual(new.teletext?.entry, "–––")
    }

    @MainActor func testFirstEscapeClosesTeletextBeforeLeavingFullScreen() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("A screen is required for full-screen keyboard input") }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let controller = PlaybackWindow(), target = Target()
        controller.attach(window)
        controller.setLivePlayback(target)
        controller.videoAvailable = true
        defer { controller.detach(); window.close() }
        window.makeKeyAndOrderFront(nil)
        controller.toggleFullScreen()
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        XCTAssertNotNil(controller.handle(escape, keyWindow: nil))
        XCTAssertNotNil(target.teletext)
        XCTAssertNil(controller.handle(escape, keyWindow: window))
        XCTAssertNil(target.teletext)
        XCTAssertTrue(controller.fullScreen)
        XCTAssertNil(controller.handle(escape, keyWindow: window))
        XCTAssertFalse(controller.fullScreen)
    }
}
