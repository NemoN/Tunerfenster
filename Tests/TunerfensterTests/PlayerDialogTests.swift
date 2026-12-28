import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

final class PlayerDialogTests: XCTestCase {
    func testTipFollowsButtonAtEitherEdgeAndResizingKeepsTheAnchorFixed() {
        let screen = CGRect(x: -1440, y: 30, width: 1440, height: 860)
        let parent = CGRect(x: -1250, y: 110, width: 860, height: 600)
        for width: CGFloat in [268, 274, 283, 352] {
            for x in [parent.minX + 32, parent.midX, parent.maxX - 18] {
                let trigger = CGRect(x: x - 12, y: parent.minY + 40, width: 24, height: 24)
                let placement = PlayerDialogPlacement(anchor: trigger, parent: parent, screen: screen, width: width)
                XCTAssertTrue(placement.above)
                XCTAssertEqual(placement.x + placement.tip, trigger.midX)
                XCTAssertGreaterThanOrEqual(placement.x, parent.minX + 10)
                XCTAssertLessThanOrEqual(placement.x + width, parent.maxX - 10)
                XCTAssertEqual(placement.frame(height: 182).minY, placement.frame(height: 336).minY)
                XCTAssertTrue(screen.contains(placement.frame(height: 1700)))
            }
        }
    }

    func testTopEdgeAndMiniPlayerUseAvailableScreenSpace() {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let mini = CGRect(x: 1024, y: 592, width: 256, height: 200)
        let trigger = CGRect(x: 1184, y: 756, width: 24, height: 24)
        let placement = PlayerDialogPlacement(anchor: trigger, parent: mini, screen: screen, width: 330)
        XCTAssertFalse(placement.above)
        XCTAssertEqual(placement.width, 330)
        XCTAssertEqual(placement.frame(height: 140).maxY, placement.frame(height: 312).maxY)
        XCTAssertLessThan(placement.frame(height: 312).maxY, trigger.minY)
        XCTAssertTrue(screen.contains(placement.frame(height: 312)))
    }

    @MainActor
    func testDialogResizesAndClosesWithParent() async throws {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 620, height: 430),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let presenter = PlayerDialogPresenter()
        defer { presenter.close(); parent.close() }
        let anchor = NSView(frame: NSRect(x: 160, y: 20, width: 30, height: 26))
        parent.contentView?.addSubview(anchor)
        parent.center()
        parent.orderBack(nil)
        presenter.anchor = anchor
        var shown = true
        let binding = Binding(get: { shown }, set: { shown = $0 })
        let controller = PlaybackWindow()
        presenter.show(width: 274, controller: controller, presented: binding,
                       content: Color.blue.frame(height: 151))
        let panel = try XCTUnwrap(presenter.panel)
        XCTAssertTrue(panel.parent === parent)
        for _ in 0..<50 where panel.frame.height != 161 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(panel.frame.height, 161)
        XCTAssertEqual(panel.frame.width, 274)
        parent.close()
        XCTAssertFalse(shown)
        XCTAssertNil(presenter.panel)
        XCTAssertNil(panel.parent)
        XCTAssertFalse(panel.isVisible)
    }
}
