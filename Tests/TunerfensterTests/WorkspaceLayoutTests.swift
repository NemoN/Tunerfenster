import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

@MainActor
final class WorkspaceLayoutTests: XCTestCase {
    func testMinimumWindowSizeKeepsControlsAndSplitViewsInsideTheViewport() {
        for mode in ViewingMode.allCases {
            for zoom in stride(from: 80, through: 135, by: 5) {
                let layout = WorkspaceLayout(mode: mode, zoom: zoom)
                let width = floor(layout.minimum.width / layout.factor)
                let height = floor(layout.minimum.height / layout.factor)
                let split = mode == .epg || mode == .recordings
                if zoom <= 100 {
                    XCTAssertEqual(layout.minimum, CGSize(width: split ? 700 : 580, height: 460))
                }
                XCTAssertGreaterThanOrEqual(width, split ? 660 : 580)
                XCTAssertGreaterThanOrEqual(height, 400)
                if mode == .recordings {
                    // List and player, draggable divider and horizontal insets.
                    XCTAssertGreaterThanOrEqual(width, 255 + 330 + 11 + 32)
                    // Two headers, status bar, insets, player, divider and details.
                    XCTAssertGreaterThanOrEqual(height, 396)
                }
            }
        }
        XCTAssertEqual(WorkspaceLayout(mode: .tv, zoom: 0).factor, 0.8)
        XCTAssertEqual(WorkspaceLayout(mode: .tv, zoom: 200).factor, 1.35)
    }

    func testCountsFitInGermanAndEnglishAndKeepTheNativeLabels() throws {
        _ = NSApplication.shared
        for labels in [["Alle", "Sender", "Sendungen", "Aufnahmen"],
                       ["All", "Channels", "Programmes", "Recordings"]] {
            let fullLabels = labels.map { $0 + "  1000+" }
            let required = WorkspaceSegmentLayout.singleLineWidth(fullLabels)
            XCTAssertGreaterThan(required, 470 - 32)
            XCTAssertLessThan(required, 840 - 32)
            for size: CGFloat in [11, 13, 18] {
                let picker = WorkspaceSegmentedPicker(title: "Filter", values: labels, selection: .constant(labels[2]),
                                                      count: { _ in "1000+" }, label: { $0 })
                let host = NSHostingView(rootView: picker.font(.system(size: size)))
                host.sizingOptions = []
                for width: CGFloat in [438, 538, 808] {
                    host.frame.size = CGSize(width: width, height: 33)
                    host.layoutSubtreeIfNeeded()
                    let control = try XCTUnwrap(segments(in: host))
                    XCTAssertEqual(control.segmentCount, 4)
                    XCTAssertEqual(control.segmentDistribution, .fillEqually)
                    XCTAssertEqual(control.selectedSegment, 2)
                    XCTAssertEqual((0..<4).compactMap { control.label(forSegment: $0) }, fullLabels)
                    XCTAssertEqual(control.frame.width, width, accuracy: 1)
                }
            }
        }
    }

    private func segments(in view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl { return control }
        for child in view.subviews {
            if let result = segments(in: child) { return result }
        }
        return nil
    }

    func testPlaybackButtonsNeverOverlapWhenTheyNeedAnotherRow() {
        for width: CGFloat in [282, 300, 330, 380] {
            let frames = RecordingTransportRows.stacked(width: width, sliderHeight: 24,
                                                        leading: .init(width: 66, height: 28),
                                                        trailing: .init(width: width - 32, height: 32))
            XCTAssertEqual(frames.count, 3)
            for (index, frame) in frames.enumerated() {
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, width)
                XCTAssertFalse(frames.dropFirst(index + 1).contains { $0.intersects(frame) })
            }
        }
    }

    func testFullScreenLayoutKeepsTransportCenteredAndToolsClearOfTitles() {
        let transport = CGSize(width: 98, height: 30)
        for width: CGFloat in [404, 532, 658, 780, 840, 980, 1440, 2560] {
            for toolWidth: CGFloat in [160, 280, 350] {
                for buttons in [transport, .zero] {
                    let frames = FullScreenControlLayout.frames(width: width, playback: buttons,
                                                               tools: CGSize(width: toolWidth, height: 30)) { _ in 40 }
                    XCTAssertEqual(frames[2].maxX, width)
                    for (i, frame) in frames.enumerated() where !frame.isEmpty {
                        XCTAssertGreaterThanOrEqual(frame.minX, 0)
                        XCTAssertLessThanOrEqual(frame.maxX, width)
                        XCTAssertFalse(frames.dropFirst(i + 1).contains { !$0.isEmpty && frame.intersects($0) })
                    }
                    if width >= 980 && buttons != .zero {
                        XCTAssertEqual(frames[1].midX, width / 2)
                        XCTAssertEqual(frames[1].midY, frames[0].midY)
                        XCTAssertEqual(frames[2].midY, frames[0].midY)
                    }
                    if width <= 532 && buttons != .zero {
                        XCTAssertEqual(frames[0].width, width)
                        XCTAssertGreaterThan(frames[1].minY, frames[0].maxY)
                    }
                }
            }
        }
    }
}
