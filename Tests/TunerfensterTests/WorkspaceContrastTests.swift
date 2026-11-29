import AppKit
import XCTest
@testable import Tunerfenster

final class WorkspaceContrastTests: XCTestCase {
    @MainActor func testSelectionTextAndOutlineInBothDarkAppearances() throws {
        for name in [NSAppearance.Name.darkAqua, .accessibilityHighContrastDarkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                for fill in [WorkspacePalette.tab, WorkspacePalette.selection] {
                    XCTAssertGreaterThanOrEqual(contrast(WorkspacePalette.selectionText, fill), 4.5)
                    XCTAssertGreaterThanOrEqual(contrast(WorkspacePalette.secondary, fill), 4.5)
                    XCTAssertGreaterThanOrEqual(contrast(WorkspacePalette.selectionBorder, fill), 3)
                }
                for surrounding in [WorkspacePalette.panel, WorkspacePalette.chromeTop, WorkspacePalette.onAir] {
                    XCTAssertGreaterThanOrEqual(contrast(WorkspacePalette.selectionBorder, surrounding), 3)
                }
            }
        }
    }

    private func contrast(_ foreground: NSColor, _ background: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let rgb = color.usingColorSpace(.sRGB) else {
                XCTFail("Cannot resolve workspace color in sRGB")
                return .nan
            }
            func linear(_ channel: CGFloat) -> CGFloat {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        let a = luminance(foreground), b = luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
