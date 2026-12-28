import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

@MainActor
final class TVWindowTests: XCTestCase {
    private let suite = "Tunerfenster.TVWindows.\(UUID().uuidString)"
    private let first = Preview(id: 1, title: "First", path: "stream/service/1", sourceState: "")
    private let second = Preview(id: 2, title: "Second", path: "stream/service/2", sourceState: "")

    private func makeFleet() throws -> ServerFleet {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let monitor = Monitor(selectionStore: SelectionStore(defaults: defaults), preferences: defaults)
        monitor.tuners = [Tuner(input: Input(uuid: "A", input: "A"), previews: [first, second],
                                hasEPG: false, unresolvedTV: false)]
        monitor.connected = true
        let node = ServerFleet.Node(profile: ServerProfile(id: "a", connection: monitor.connection), monitor: monitor)
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: [node], activeID: "a", persistSelection: { _ in })
        addTeardownBlock { @MainActor [suite] in
            fleet.shutdown()
            defaults.removePersistentDomain(forName: suite)
        }
        return fleet
    }

    func testIndependentPlayersSurviveModeChangesAndCloseSeparately() throws {
        let fleet = try makeFleet()
        let windows = fleet.tvWindows
        windows.open(fleet.active, preview: first)
        windows.open(fleet.active, preview: second)
        XCTAssertEqual(windows.sessions.count, 2)
        let a = windows.sessions[0], b = windows.sessions[1]
        XCTAssertFalse(a.player === b.player)
        XCTAssertFalse(a.player === fleet.active.player(for: "A"))
        let revision = a.player.streamRevision
        fleet.setMode(.epg)
        fleet.setMode(.recordings)
        XCTAssertEqual(a.player.streamRevision, revision)
        XCTAssertEqual(a.window?.isVisible, true)
        XCTAssertEqual(b.window?.isVisible, true)
        a.select(.init(second, channel: nil))
        a.goBack()
        XCTAssertEqual(a.title, "First")
        XCTAssertEqual(b.title, "Second")
        XCTAssertNil(b.previous)
        XCTAssertEqual(fleet.active.viewingMode, .recordings)
        a.window?.close()
        XCTAssertEqual(windows.sessions.map(\.id), [b.id])
        fleet.shutdown()
        XCTAssertTrue(windows.sessions.isEmpty)
    }

    func testFullScreenControlsFollowOnlyTheirOwnWindow() throws {
        let fleet = try makeFleet(), windows = fleet.tvWindows
        windows.open(fleet.active, preview: first)
        windows.open(fleet.active, preview: second)
        let a = try XCTUnwrap(windows.sessions.first?.window)
        let b = try XCTUnwrap(windows.sessions.last?.window)
        let firstPanels = try XCTUnwrap((a.contentView as? NSHostingView<TVWindowView>)?.rootView.panels)
        let secondPanels = try XCTUnwrap((b.contentView as? NSHostingView<TVWindowView>)?.rootView.panels)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: a)
        XCTAssertTrue(firstPanels.fullScreen)
        XCTAssertTrue(firstPanels.controls.visible)
        XCTAssertFalse(secondPanels.fullScreen)
        XCTAssertFalse(secondPanels.controls.visible)
        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: a)
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: a)
        XCTAssertFalse(firstPanels.fullScreen)
        XCTAssertFalse(firstPanels.controls.visible)
    }

    func testDetachingOnlySuspendsTheMatchingMosaicPreview() throws {
        let fleet = try makeFleet(), monitor = fleet.active
        let tile = try XCTUnwrap(monitor.tuners.first)
        let windows = fleet.tvWindows
        windows.open(monitor, preview: first, tileID: tile.id)
        let window = try XCTUnwrap(windows.sessions.first)
        XCTAssertTrue(monitor.playbackTuners.isEmpty)
        XCTAssertEqual(monitor.preview(for: tile), first)
        monitor.tuners = [tile]
        XCTAssertTrue(monitor.isDetached(tile))
        monitor.select(second, for: tile)
        XCTAssertEqual(monitor.playbackTuners.map(\.id), [tile.id])
        monitor.select(first, for: tile)
        window.select(.init(second, channel: nil))
        XCTAssertFalse(monitor.isDetached(tile))
        windows.open(monitor, preview: first, tileID: tile.id)
        XCTAssertTrue(monitor.isDetached(tile))
        windows.sessions.last?.window?.close()
        XCTAssertFalse(monitor.isDetached(tile))
        XCTAssertEqual(monitor.preview(for: tile), first)
    }

    func testKeyboardCommandsOnlyReachTheirOwnPlayer() throws {
        let fleet = try makeFleet(), windows = fleet.tvWindows
        windows.open(fleet.active, preview: first)
        windows.open(fleet.active, preview: second)
        let a = windows.sessions[0], b = windows.sessions[1]
        func press(_ character: String, modifiers: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                         windowNumber: a.window!.windowNumber, context: nil, characters: character,
                                         charactersIgnoringModifiers: character, isARepeat: false, keyCode: 0)!
            return a.handle(event)
        }
        XCTAssertFalse(press("m", modifiers: .command))
        a.showGuide = true
        XCTAssertFalse(press("m"))
        XCTAssertFalse(press("1"))
        XCTAssertNil(a.numbers.label)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: a.window!.windowNumber, context: nil, characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        XCTAssertTrue(a.handle(escape))
        XCTAssertFalse(a.showGuide)
        XCTAssertTrue(a.muted)
        XCTAssertTrue(press("m"))
        XCTAssertFalse(a.muted)
        XCTAssertTrue(b.muted)
        a.select(.init(second, channel: nil))
        XCTAssertTrue(press("0"))
        XCTAssertEqual(a.title, "First")
        XCTAssertEqual(b.title, "Second")
        XCTAssertTrue(press("1"))
        XCTAssertEqual(a.numbers.label, "1")
        XCTAssertNil(b.numbers.label)
        a.window?.close()
        XCTAssertNil(a.numbers.label)
    }

    func testChangingPreviewOnSameTunerCanDetachAgain() throws {
        let fleet = try makeFleet(), monitor = fleet.active
        let tile = try XCTUnwrap(monitor.tuners.first)
        let windows = fleet.tvWindows
        windows.open(monitor, preview: first, tileID: tile.id)
        monitor.select(second, for: tile)
        windows.open(monitor, preview: second, tileID: tile.id)
        XCTAssertEqual(windows.sessions.count, 2)
        XCTAssertTrue(monitor.isDetached(tile))
        windows.sessions.first?.window?.close()
        XCTAssertTrue(monitor.isDetached(tile))
        windows.sessions.last?.window?.close()
        XCTAssertFalse(monitor.isDetached(tile))
    }

    func testAudioFocusAndVolumeAreIndependent() throws {
        let fleet = try makeFleet(), windows = fleet.tvWindows
        windows.open(fleet.active, preview: first)
        windows.open(fleet.active, preview: second)
        let a = windows.sessions[0], b = windows.sessions[1]
        XCTAssertTrue(a.muted && b.muted)
        a.setVolume(35)
        a.setMuted(false)
        b.setMuted(false)
        XCTAssertTrue(a.muted)
        XCTAssertFalse(b.muted)
        XCTAssertEqual(b.volume, 100)
        XCTAssertEqual(a.volume, 35)
        fleet.active.toggleAudio("A")
        XCTAssertTrue(b.muted)
        b.setMuted(false)
        XCTAssertNil(fleet.active.audioID)
        windows.exclusiveAudio = false
        a.setMuted(false)
        XCTAssertFalse(a.muted || b.muted)
        windows.exclusiveAudio = true
        XCTAssertNotEqual(a.muted, b.muted)
    }
}
