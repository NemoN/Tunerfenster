import XCTest
import AppKit
import SwiftUI
@testable import Tunerfenster

final class TVChannelDrawerTests: XCTestCase {
    func testChannelOrderUsesNumericValuesAndNaturalNamesAcrossTheWholeList() {
        let rows = [
            Channel(uuid: "a", name: "News 10", number: 2),
            Channel(uuid: "b", name: "News 2", number: 10),
            Channel(uuid: "c", name: "arte", number: 2),
            Channel(uuid: "d", name: "ZDF", number: 2.5),
            Channel(uuid: "e", name: "Alpha"),
            Channel(uuid: "f", name: "News 2", number: 0)
        ].map(TVChannelRow.init)
        let numbers = TVChannelOrder.number.sorted(rows)
        let names = TVChannelOrder.name.sorted(rows)
        XCTAssertEqual(numbers.map(\.id), ["c", "a", "d", "b", "e", "f"])
        XCTAssertEqual(names.map(\.id), ["e", "c", "b", "f", "a", "d"])
        XCTAssertEqual(TVChannelRow.matching("news", in: names).map(\.id), ["b", "f", "a"])
        XCTAssertEqual(names.adjacentChannel("c", 1)?.uuid, "b")
        for order in [TVChannelOrder.number, .name] {
            let sorted = order.sorted(rows)
            let sections = order.sections(sorted, history: ["d"], frequent: ["a"], searching: false)
            XCTAssertEqual(sections.first.map(\.id), sorted.map(\.id))
            XCTAssertTrue(sections.others.isEmpty)
            XCTAssertEqual(sections.heading, order)
        }
    }

    func testHistoryOrdersKeepManualOrderAndSeparateOnlyVisibleMatches() {
        let rows = ["c", "a", "b"].map { TVChannelRow(channel: Channel(uuid: $0, name: $0)) }
        for order in [TVChannelOrder.recent, .frequent] {
            let sorted = order.sorted(rows)
            let groups = order.sections(sorted, history: ["a", "hidden"], frequent: ["b"], searching: false)
            XCTAssertEqual(groups.first.map(\.id), order == .recent ? ["a"] : ["b"])
            XCTAssertEqual(groups.others.map(\.id), order == .recent ? ["c", "b"] : ["c", "a"])
            let search = order.sections(sorted, history: ["a"], frequent: ["b"], searching: true)
            XCTAssertEqual(search.first.map(\.id), ["c", "a", "b"])
            XCTAssertNil(search.heading)
            let empty = order.sections(sorted, history: [], frequent: [], searching: false)
            XCTAssertEqual(empty.first.map(\.id), ["c", "a", "b"])
            XCTAssertNil(empty.heading)
        }
    }

    @MainActor func testChannelOrderFollowsTheServerAccountAndRestoresTheDefault() throws {
        let suite = "TVChannelOrder.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SelectionStore(defaults: defaults)
        let connection = Connection(address: "http://tv.test", username: "one", password: "")
        var other = connection
        other.username = "two"
        let monitor = Monitor(selectionStore: store, preferences: defaults)
        monitor.loadSelections(for: connection)
        XCTAssertEqual(monitor.tvChannelOrder, .recent)
        monitor.setTVChannelOrder(.name)
        monitor.loadSelections(for: other)
        XCTAssertEqual(monitor.tvChannelOrder, .recent)
        monitor.setTVChannelOrder(.number)
        let reopened = Monitor(selectionStore: store, preferences: defaults)
        reopened.loadSelections(for: connection)
        XCTAssertEqual(reopened.tvChannelOrder, .name)
        reopened.setTVChannelOrder(.recent)
        reopened.loadSelections(for: other)
        XCTAssertEqual(reopened.tvChannelOrder, .number)
        reopened.loadSelections(for: connection)
        XCTAssertEqual(reopened.tvChannelOrder, .recent)
    }

    @MainActor func testSwitchingOrderRefreshesTheListAndPreservesGroupsAndHiddenChannels() async throws {
        let suite = "TVChannelList.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = Monitor(selectionStore: .init(defaults: defaults), preferences: defaults) { connection in
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [ManagementURLProtocol.self]
            return API(connection: connection, configuration: config)
        }
        defer { monitor.shutdown(); ManagementURLProtocol.response = nil }
        ManagementURLProtocol.response = { request in
            guard request.url?.path == "/api/channel/grid" else { return Data(#"{"entries":[],"total":0}"#.utf8) }
            return Data("""
                {"entries":[{"uuid":"a","name":"Zulu","number":1},
                            {"uuid":"b","name":"Alpha","number":2},
                            {"uuid":"c","name":"Bravo","number":3},
                            {"uuid":"d","name":"Delta","number":4}],"total":4}
                """.utf8)
        }
        monitor.start(initialConnection: .init(address: "https://channels.invalid", username: "test",
                                               password: UUID().uuidString, remoteAccess: true))
        for _ in 0..<100 where !monitor.connected { try await Task.sleep(for: .milliseconds(20)) }
        guard monitor.connected else { return XCTFail("Could not load test channels") }
        let group = ChannelLibrary.Group(name: "Test", members: ["a", "c", "d"])
        monitor.saveChannelLibrary(.init(groups: [group], order: ["c", "a", "b"], hidden: ["d"]))
        XCTAssertEqual(monitor.tvListRows.map(\.id), ["c", "a", "b"])
        monitor.setTVChannelOrder(.name)
        XCTAssertEqual(monitor.tvListRows.map(\.id), ["b", "c", "a"])
        monitor.tvGroup = group.id
        XCTAssertEqual(monitor.tvListRows.map(\.id), ["c", "a"])
        monitor.setTVChannelOrder(.number)
        XCTAssertEqual(monitor.tvListRows.map(\.id), ["a", "c"])
        monitor.tvGroup = ""
        XCTAssertEqual(monitor.tvListRows.map(\.id), ["a", "b", "c"])
        monitor.setTVChannelOrder(.recent)
        XCTAssertEqual(monitor.tvListRows.map(\.id), ["c", "a", "b"])
    }

    func testLogoHelpIncludesOnlyKnownQualityWithoutRepeatingChannelSuffix() {
        XCTAssertEqual(TVChannelRow.logoHelp("2 · ZDF", quality: .hd), "2 · ZDF · HD")
        XCTAssertEqual(TVChannelRow.logoHelp("RTL", quality: .sd), "RTL · SD")
        XCTAssertEqual(TVChannelRow.logoHelp("1 · Das Erste HD", quality: .hd), "1 · Das Erste HD")
        XCTAssertEqual(TVChannelRow.logoHelp("Kultur (hd)", quality: .hd), "Kultur (hd)")
        XCTAssertEqual(TVChannelRow.logoHelp("Test UHD", quality: .hd), "Test UHD · HD")
        XCTAssertEqual(TVChannelRow.logoHelp("Test", quality: .fullHD), "Test · FHD")
        XCTAssertEqual(TVChannelRow.logoHelp("Test", quality: .ultraHD), "Test · UHD")
        XCTAssertEqual(TVChannelRow.logoHelp("arte", quality: nil), "arte")
    }

    func testDrawerOpensOutsideTheRequestedEdge() throws {
        let display = NSRect(x: -1500, y: 30, width: 1500, height: 850)
        let centered = NSRect(x: -1150, y: 100, width: 800, height: 700)
        let right = try XCTUnwrap(TVChannelDrawerPlacement.fitting(parent: centered, visible: display, side: .right))
        XCTAssertEqual(right.side, .right)
        XCTAssertEqual(right.frame.minX, centered.maxX)
        XCTAssertEqual(centered.maxY - right.frame.maxY, 68)
        XCTAssertEqual(right.frame.minY - centered.minY, 68)
        XCTAssertTrue(display.contains(right.frame))

        let left = try XCTUnwrap(TVChannelDrawerPlacement.fitting(parent: centered, visible: display, side: .left))
        XCTAssertEqual(left.side, .left)
        XCTAssertEqual(left.frame.maxX, centered.minX)
        XCTAssertEqual(left.frame.height, right.frame.height)
        XCTAssertTrue(display.contains(left.frame))
    }

    func testLackOfSpaceOnRequestedSideDoesNotUseOppositeEdge() {
        let display = NSRect(x: 0, y: 30, width: 1000, height: 700)
        let nearRightEdge = NSRect(x: 340, y: 70, width: 620, height: 620)
        XCTAssertNil(TVChannelDrawerPlacement.fitting(parent: nearRightEdge, visible: display, side: .right))
        XCTAssertNotNil(TVChannelDrawerPlacement.fitting(parent: nearRightEdge, visible: display, side: .left))
    }

    func testOpeningMovesWindowJustEnoughForRequestedSide() throws {
        let display = NSRect(x: -1000, y: 30, width: 1000, height: 700)
        let nearLeftEdge = NSRect(x: -960, y: 70, width: 620, height: 620)
        let left = try XCTUnwrap(TVChannelDrawerPlacement.opening(parent: nearLeftEdge, visible: display, side: .left))
        XCTAssertEqual(left.parentFrame, nearLeftEdge.offsetBy(dx: 168, dy: 0))
        XCTAssertEqual(left.placement.frame.maxX, left.parentFrame.minX)
        XCTAssertTrue(display.contains(left.placement.frame))

        let nearRightEdge = nearLeftEdge.offsetBy(dx: 300, dy: 0)
        let right = try XCTUnwrap(TVChannelDrawerPlacement.opening(parent: nearRightEdge, visible: display, side: .right))
        XCTAssertEqual(right.parentFrame, nearRightEdge.offsetBy(dx: -168, dy: 0))
        XCTAssertEqual(right.placement.frame.minX, right.parentFrame.maxX)
        XCTAssertTrue(display.contains(right.placement.frame))
        XCTAssertEqual(TVChannelDrawerPlacement.opening(parent: nearRightEdge, visible: display, side: .left)?.parentFrame,
                       nearRightEdge)
    }

    func testOpeningFallsBackWhenDisplayCannotFitBothWindows() {
        let display = NSRect(x: 0, y: 30, width: 1000, height: 700)
        let window = display.insetBy(dx: 100, dy: 30)
        XCTAssertNil(TVChannelDrawerPlacement.opening(parent: window, visible: display, side: .left))
        XCTAssertNil(TVChannelDrawerPlacement.opening(parent: window, visible: display, side: .right))
    }

    func testLogoWidthReducesTheSpaceNeededOutsideTheTVWindow() throws {
        let display = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let parent = NSRect(x: 100, y: 30, width: 900, height: 620)
        XCTAssertNil(TVChannelDrawerPlacement.opening(parent: parent, visible: display, side: .right))
        let right = try XCTUnwrap(TVChannelDrawerPlacement.opening(parent: parent, visible: display, side: .right, logosOnly: true))
        XCTAssertEqual(right.parentFrame, parent.offsetBy(dx: -100, dy: 0))
        XCTAssertEqual(right.placement.frame.width, 92)
        XCTAssertEqual(right.placement.frame.minX, right.parentFrame.maxX)
        let left = try XCTUnwrap(TVChannelDrawerPlacement.opening(parent: parent, visible: display, side: .left, logosOnly: true))
        XCTAssertEqual(left.parentFrame, parent)
        XCTAssertEqual(left.placement.frame.width, 92)
        XCTAssertEqual(left.placement.frame.maxX, parent.minX)
    }

    @MainActor
    func testAppKitAttachesDrawerWithoutChangingParentFrame() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main,
              screen.visibleFrame.width >= 750, screen.visibleFrame.height >= 500 else {
            throw XCTSkip("A macOS display with room for both windows is required")
        }
        let visible = screen.visibleFrame
        let parent = NSWindow(contentRect: NSRect(x: visible.minX + 20, y: visible.minY + 30, width: 400, height: 460),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let frame = parent.frame
        let suite = "TVChannelDrawerTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let playback = PlaybackWindow(defaults: defaults)
        let drawer = playback.channelDrawer
        let monitor = Monitor()
        defer { drawer.close(restoreFocus: false) }

        XCTAssertTrue(drawer.open(attachedTo: parent, on: .right, playbackWindow: playback, monitor: monitor, serverID: "test"))
        let child = try XCTUnwrap(parent.childWindows?.first)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(parent.frame, frame)
        XCTAssertEqual(child.frame.minX, frame.maxX, accuracy: 1)
        XCTAssertEqual(child.frame.width, TVChannelDrawerPlacement.idealWidth, accuracy: 1)
        XCTAssertFalse(child.isOpaque)

        let shifted = frame.offsetBy(dx: 25, dy: 5)
        parent.setFrame(shifted, display: false)
        XCTAssertEqual(child.frame.minX, shifted.maxX, accuracy: 1)
        XCTAssertEqual(drawer.side, .right)

        var taller = shifted
        taller.size.height += 64
        parent.setFrame(taller, display: false)
        XCTAssertEqual(parent.frame, taller)
        XCTAssertEqual(child.frame.height, taller.height - 136, accuracy: 1)
        XCTAssertEqual(taller.maxY - child.frame.maxY, 68, accuracy: 1)
        XCTAssertEqual(child.frame.minY - taller.minY, 68, accuracy: 1)

        parent.setFrame(shifted, display: false)
        XCTAssertEqual(child.frame.height, shifted.height - 136, accuracy: 1)

        let moved = NSRect(x: visible.maxX - frame.width - 20, y: frame.minY, width: frame.width, height: frame.height)
        parent.setFrame(moved, display: false)
        XCTAssertEqual(parent.frame, moved)
        XCTAssertFalse(drawer.isOpen)
        XCTAssertTrue(parent.childWindows?.isEmpty ?? true)

        XCTAssertTrue(drawer.open(attachedTo: parent, on: .left, playbackWindow: playback, monitor: monitor, serverID: "test"))
        let leftChild = try XCTUnwrap(parent.childWindows?.first)
        XCTAssertEqual(leftChild.frame.maxX, moved.minX, accuracy: 1)
        XCTAssertEqual(drawer.side, .left)
        XCTAssertEqual(parent.frame, moved)
        drawer.close(restoreFocus: false)
        XCTAssertTrue(parent.childWindows?.isEmpty ?? true)

        XCTAssertTrue(drawer.open(attachedTo: parent, on: .right, playbackWindow: playback, monitor: monitor, serverID: "test"))
        let rightChild = try XCTUnwrap(parent.childWindows?.first)
        XCTAssertEqual(parent.frame, moved.offsetBy(dx: -188, dy: 0))
        XCTAssertEqual(rightChild.frame.minX, parent.frame.maxX, accuracy: 1)
        drawer.close(restoreFocus: false)
        XCTAssertEqual(parent.frame, moved)
        XCTAssertTrue(parent.childWindows?.isEmpty ?? true)

        XCTAssertTrue(drawer.open(attachedTo: parent, on: .right, playbackWindow: playback, monitor: monitor, serverID: "test"))
        let manualPosition = parent.frame.offsetBy(dx: -25, dy: 5)
        parent.setFrame(manualPosition, display: false)
        drawer.close(restoreFocus: false)
        XCTAssertEqual(parent.frame, manualPosition)
    }

    @MainActor
    func testRestoresSavedSideAfterLeavingTVAndRecreatingPlaybackWindow() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main,
              screen.visibleFrame.width >= 750, screen.visibleFrame.height >= 500 else {
            throw XCTSkip("A macOS display with room for both windows is required")
        }
        let suite = "TVChannelDrawerTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let visible = screen.visibleFrame
        let parent = NSWindow(contentRect: NSRect(x: visible.midX - 200, y: visible.minY + 30, width: 400, height: 430),
                              styleMask: .borderless, backing: .buffered, defer: false)
        parent.orderFront(nil)
        defer { parent.orderOut(nil) }
        let context = PlaybackWindow.ChannelDrawerContext(monitor: Monitor(), serverID: "test", logosOnly: true)
        let playback = PlaybackWindow(defaults: defaults)
        defer { playback.detach() }
        playback.attach(parent)
        playback.setChannelDrawerContext(context)
        XCTAssertFalse(playback.channelDrawer.isOpen)

        XCTAssertTrue(playback.openChannelDrawer(on: .left, takeFocus: false))
        playback.setChannelDrawerContext(nil)
        XCTAssertFalse(playback.channelDrawer.isOpen)
        playback.setChannelDrawerContext(context)
        XCTAssertEqual(playback.channelDrawer.side, .left)

        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: parent.windowNumber, context: nil, characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        playback.panelOpened()
        XCTAssertNotNil(playback.handle(escape, keyWindow: parent))
        XCTAssertTrue(playback.channelDrawer.isOpen)
        var showing = true
        let guide = UUID()
        playback.panelOpened(id: guide, presentation: Binding(get: { showing }, set: { showing = $0 }))
        XCTAssertNil(playback.handle(escape, keyWindow: parent))
        XCTAssertFalse(showing)
        XCTAssertTrue(playback.channelDrawer.isOpen)
        playback.panelClosed(id: guide)
        XCTAssertNotNil(playback.handle(escape, keyWindow: parent))
        playback.panelClosed()
        XCTAssertNil(playback.handle(escape, keyWindow: parent))
        XCTAssertFalse(playback.channelDrawer.isOpen)
        XCTAssertTrue(playback.openChannelDrawer(on: .right, takeFocus: false))
        playback.detach()
        let reopened = PlaybackWindow(defaults: defaults)
        defer { reopened.detach() }
        reopened.setChannelDrawerContext(context)
        XCTAssertFalse(reopened.channelDrawer.isOpen)
        reopened.attach(parent)
        XCTAssertEqual(reopened.channelDrawer.side, .right)

        reopened.channelDrawer.dismiss()
        XCTAssertNil(TVChannelDrawer(defaults: defaults).savedSide)
        reopened.setChannelDrawerContext(nil)
        reopened.setChannelDrawerContext(context)
        XCTAssertFalse(reopened.channelDrawer.isOpen)
    }

    func testChannelNumbersInTitlesAndSearch() {
        let german = AppLanguage.german.locale
        let english = AppLanguage.english.locale
        let rows = [
            TVChannelRow(channel: Channel(uuid: "a", name: "arte", number: 123)),
            TVChannelRow(channel: Channel(uuid: "b", name: "Regional", number: 1234.5)),
            TVChannelRow(channel: Channel(uuid: "c", name: "Kanal 12")),
            TVChannelRow(channel: Channel(uuid: "d", name: "Radio", number: 0))
        ]
        XCTAssertEqual(rows.map { $0.title(locale: german) }, ["123 · arte", "1234,5 · Regional", "Kanal 12", "Radio"])
        XCTAssertEqual(rows[1].title(locale: english), "1234.5 · Regional")
        XCTAssertEqual(TVChannelRow.matching("12", in: rows, locale: german).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(TVChannelRow.matching("1234,5", in: rows, locale: german).map(\.id), ["b"])
        XCTAssertEqual(TVChannelRow.matching("1234.5", in: rows, locale: english).map(\.id), ["b"])
        XCTAssertEqual(TVChannelRow.matching("ART", in: rows, locale: german).map(\.id), ["a"])
        XCTAssertTrue(TVChannelRow.matching("0", in: rows, locale: german).isEmpty)
    }

    func testRowsCombineReceptionTypesAndKeepOneRowPerChannel() throws {
        let data = Data("""
        [
          {"uuid":"a","name":"News","number":10,"tags":["favorites","news"],"services":["cable","sat"]},
          {"uuid":"b","name":"Culture","number":2,"tags":["favorites"],"services":["culture"]},
          {"uuid":"c","name":"Weather","number":1,"services":["weather"]},
          {"uuid":"d","name":"Disabled","enabled":false,"tags":["favorites"],"services":["sat"]},
          {"uuid":"e","name":"Cable","tags":["favorites"],"services":["cable"]},
          {"uuid":"f","name":"Satellite","tags":["favorites"],"services":["satellite-only"]},
          {"uuid":"g","name":"Unmapped","tags":["favorites"],"services":["missing"]}
        ]
        """.utf8)
        let channels = try JSONDecoder().decode([Channel].self, from: data)
        let choices = ["cable", "sat", "culture", "weather", "satellite-only"].map { id in
            StreamChoice(service: Service(uuid: id), name: id, mapped: true,
                         multiplex: Multiplex(uuid: id, delsys: id == "cable" ? "DVB-C" : "DVB-S2"))
        }
        func tuner(_ name: String) -> Tuner {
            Tuner(input: Input(uuid: name, input: name), previews: [], hasEPG: false, unresolvedTV: false)
        }
        let cable = tuner("DVB-C #1"), satellite = tuner("DVB-S2 #1")
        let favorites = TVChannelRow.rows(channels: channels, choices: choices, group: "favorites", tuners: [cable, satellite])
        XCTAssertEqual(favorites.map(\.id), ["b", "a", "e", "f"])
        XCTAssertEqual(TVChannelRow.matching("NEWS", in: favorites).map(\.id), ["a"])
        XCTAssertTrue(TVChannelRow.matching("weather", in: favorites).isEmpty)
        XCTAssertEqual(TVChannelRow.matching("", in: favorites).map(\.id), favorites.map(\.id))
        XCTAssertEqual(TVChannelRow.rows(channels: channels, choices: choices, group: "", tuners: [cable, satellite]).map(\.id),
                       ["c", "b", "a", "e", "f"])
        XCTAssertEqual(TVChannelRow.rows(channels: channels, choices: choices, group: "", tuners: [cable]).map(\.id),
                       ["a", "e"])

        let dual = try XCTUnwrap(favorites.first { $0.id == "a" }?.channel)
        let satelliteOnly = try XCTUnwrap(favorites.first { $0.id == "f" }?.channel)
        let target = ChannelPlayback.target(channel: satelliteOnly, tuners: [cable, satellite], choices: choices, preferredID: cable.id)
        XCTAssertEqual(target?.0.id, satellite.id)
        XCTAssertEqual(target?.1.id, "satellite-only")
        XCTAssertEqual(ChannelPlayback.target(channel: dual, tuners: [cable, satellite], choices: choices, preferredID: cable.id)?.1.id, "cable")
        XCTAssertEqual(ChannelPlayback.target(channel: dual, tuners: [cable, satellite], choices: choices, preferredID: satellite.id)?.1.id, "sat")
    }
}
