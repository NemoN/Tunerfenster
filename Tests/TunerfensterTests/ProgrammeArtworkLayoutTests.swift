import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

@MainActor
final class ProgrammeArtworkLayoutTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                              bytesPerRow: 1600, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testWidthProposalsDoNotChangeTheVisibleTextOrImage() throws {
        _ = NSApplication.shared
        let content = IllustratedProgrammeText.Content()
        let image = try image()
        let description = String(repeating: "An der Küste liegt eine kleine Werft. ", count: 35)
        content.update(image: image, text: description)
        let text = try XCTUnwrap(content.subviews.compactMap { $0 as? NSTextView }.first)
        let artwork = try XCTUnwrap(content.subviews.compactMap { $0 as? NSImageView }.first)
        for width: CGFloat in [665, 389, 390] {
            let height = content.measuredHeight(for: width)
            content.frame.size = CGSize(width: width, height: height)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(max(text.frame.maxY, artwork.frame.maxY), height)
            let frames = content.subviews.map(\.frame)
            let exclusions = text.textContainer?.exclusionPaths.map(\.bounds)
            text.setSelectedRange(NSRange(location: 3, length: 8))
            for proposal: CGFloat in [680.68, 350, 390, 389.5, width] {
                XCTAssertGreaterThan(content.measuredHeight(for: proposal), 0)
                XCTAssertEqual(content.subviews.map(\.frame), frames)
                XCTAssertEqual(text.textContainer?.exclusionPaths.map(\.bounds), exclusions)
                XCTAssertEqual(text.selectedRange(), NSRange(location: 3, length: 8))
            }
            XCTAssertEqual(exclusions?.isEmpty, width < 390)
        }
        content.update(image: image, text: "Kurz.")
        XCTAssertLessThan(content.measuredHeight(for: 390), content.frame.height)
    }

    func testGuideScrollsWithoutChangingProgrammeWidthAtTheOverflowThreshold() async throws {
        _ = NSApplication.shared
        let image = try image()
        let details = IllustratedProgrammeText(image: image, text: String(repeating: "Am Hafen. ", count: 120))
        let host = NSHostingView(rootView: ProgrammeDetailScrollView {
            details.fixedSize(horizontal: false, vertical: true).padding(14)
        })
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 681, height: 120),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        func settle() async {
            window.layoutIfNeeded()
            await Task.yield()
            window.layoutIfNeeded()
        }
        func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let match = view as? T { return match }
            for child in view.subviews {
                if let match = descendant(type, in: child) { return match }
            }
            return nil
        }

        await settle()
        let scroll = try XCTUnwrap(descendant(NSScrollView.self, in: host))
        let content = try XCTUnwrap(descendant(IllustratedProgrammeText.Content.self, in: host))
        let document = try XCTUnwrap(scroll.documentView)
        let height = document.frame.height
        XCTAssertGreaterThan(content.frame.width, 600)
        XCTAssertGreaterThan(height, scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 50))
        XCTAssertGreaterThan(scroll.documentVisibleRect.minY, 0)
        for delta: CGFloat in [200, -4, 1, -1, 2, -2, 200] {
            window.setContentSize(NSSize(width: 681, height: height + delta))
            await settle()
            let available = NSScrollView.contentSize(forFrameSize: host.bounds.size, horizontalScrollerClass: nil,
                                                    verticalScrollerClass: NSScroller.self, borderType: .noBorder,
                                                    controlSize: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
            XCTAssertEqual(content.frame.width, floor(available.width) - 28, accuracy: 1)
            XCTAssertEqual(content.frame.height, content.measuredHeight(for: content.frame.width), accuracy: 1)
        }
        XCTAssertLessThanOrEqual(document.frame.height, scroll.contentSize.height)
    }
}
