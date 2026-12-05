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

    @MainActor func testDetailPanelsStandOutInLightModeAndHaveNoDecorativeOutlineInDarkMode() throws {
        for name in [NSAppearance.Name.aqua, .accessibilityHighContrastAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                for fill in [WorkspacePalette.detailPanelTop, WorkspacePalette.detailPanelBottom] {
                    XCTAssertGreaterThan(contrast(WorkspacePalette.panelBorder, fill), 1.2)
                    XCTAssertGreaterThanOrEqual(contrast(WorkspacePalette.secondary, fill), 4.5)
                }
                if name == .aqua {
                    let gradient = contrast(WorkspacePalette.detailPanelTop, WorkspacePalette.detailPanelBottom)
                    XCTAssertGreaterThan(gradient, 1.02)
                    XCTAssertLessThan(gradient, 1.1)
                }
                XCTAssertEqual(WorkspacePalette.panelBorder.usingColorSpace(.sRGB)?.alphaComponent, 1)
            }
        }
        for name in [NSAppearance.Name.darkAqua, .accessibilityHighContrastDarkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(WorkspacePalette.panelBorder.usingColorSpace(.sRGB)?.alphaComponent, 0)
                XCTAssertEqual(contrast(WorkspacePalette.detailPanelTop, WorkspacePalette.detailPanelBottom), 1)
            }
        }
    }

    @MainActor func testVideoLiveBadgeHasReadableWhiteText() {
        XCTAssertGreaterThanOrEqual(contrast(.white, WorkspacePalette.videoLiveBadge), 4.5)
    }

    @MainActor func testProgrammeLiveRedMatchesBadgeInStandardAndDarkAppearances() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastDarkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(WorkspacePalette.programmeLive.usingColorSpace(.sRGB),
                               WorkspacePalette.videoLiveBadge.usingColorSpace(.sRGB))
            }
        }
    }

    @MainActor func testProgrammeLiveRedHasReadableTextOnLightSurfaces() throws {
        for name in [NSAppearance.Name.aqua, .accessibilityHighContrastAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                let red = WorkspacePalette.programmeLive
                for background in [WorkspacePalette.panel, WorkspacePalette.detailPanelTop,
                                   WorkspacePalette.detailPanelBottom, WorkspacePalette.control] {
                    XCTAssertGreaterThanOrEqual(contrast(red, background), 4.5)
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
