import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

final class ChannelLogoArtworkTests: XCTestCase {
    @MainActor func testSidebarCentersVisibleInkWithUnevenTransparentMargins() {
        let image = NSImage(size: CGSize(width: 128, height: 64), flipped: false) { _ in
            NSColor.black.setFill()
            NSRect(x: 8, y: 40, width: 64, height: 16).fill()
            return true
        }
        let info = ChannelLogoContrast.sidebar(for: image, on: .light)
        XCTAssertFalse(info.needsBacking)
        XCTAssertTrue(ChannelLogoContrast.sidebar(for: image, on: .dark).needsBacking)
        XCTAssertEqual(info.bounds.midX, 40.0 / 128, accuracy: 0.02)
        XCTAssertEqual(info.bounds.midY, 16.0 / 64, accuracy: 0.02)
        let layout = TVChannelLogoLayout(image: image.size, bounds: info.bounds, compact: true, backed: false, percent: 100)
        XCTAssertEqual(layout.markSize.width, 64, accuracy: 0.01)
        XCTAssertEqual(layout.markSize.height, 16, accuracy: 1)
        XCTAssertEqual(layout.offset.width, 24, accuracy: 1)
        XCTAssertEqual(layout.offset.height, 16, accuracy: 1)
    }

    func testSidebarFitsBothTallAndWideLogosAtEverySize() {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        for size in [CGSize(width: 96, height: 96), CGSize(width: 400, height: 71)] {
            for compact in [true, false] {
                for backed in [true, false] {
                    for percent in [65.0, 100, 115] {
                        let layout = TVChannelLogoLayout(image: size, bounds: full, compact: compact,
                                                         backed: backed, percent: percent)
                        XCTAssertEqual(layout.offset, .zero)
                        XCTAssertLessThanOrEqual(layout.markSize.width + (backed ? 6 : 0), 70.01)
                        XCTAssertLessThanOrEqual(layout.markSize.height + (backed ? 3 : 0), compact ? 29.01 : 46.01)
                        XCTAssertEqual(layout.imageSize.width / layout.imageSize.height, size.width / size.height, accuracy: 0.001)
                        if size.width == size.height && percent == 100 {
                            XCTAssertEqual(layout.markSize.height, compact ? 26 : 40, accuracy: 0.001)
                        }
                    }
                }
            }
        }
    }

    @MainActor func testSidebarBacksWhiteLetteringNextToAColorBlockOnlyInLightMode() {
        let image = NSImage(size: CGSize(width: 128, height: 64), flipped: false) { _ in
            NSColor.red.setFill()
            NSRect(x: 8, y: 8, width: 48, height: 48).fill()
            NSColor.white.setFill()
            for x in [68, 84, 100] {
                NSRect(x: x, y: 24, width: 6, height: 24).fill()
            }
            return true
        }
        XCTAssertTrue(ChannelLogoContrast.sidebar(for: image, on: .light).needsBacking)
        XCTAssertFalse(ChannelLogoContrast.sidebar(for: image, on: .dark).needsBacking)
        XCTAssertNil(ChannelLogoContrast.backdrop(for: image, on: .light))
    }

    @MainActor func testTransparentLogoBackingDependsOnItsInkAndAppearance() throws {
        func image(foreground: [UInt8], background: [UInt8]) throws -> NSImage {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 32,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let pixels = try XCTUnwrap(rep.bitmapData)
            for y in 0..<32 {
                for x in 0..<64 {
                    let color = (16..<48).contains(x) && (8..<24).contains(y) ? foreground : background
                    for component in 0..<4 { pixels[y * rep.bytesPerRow + x * 4 + component] = color[component] }
                }
            }
            let image = NSImage(size: NSSize(width: 64, height: 32))
            image.addRepresentation(rep)
            return image
        }
        let white: [UInt8] = [255, 255, 255, 255], black: [UInt8] = [0, 0, 0, 255]
        let red: [UInt8] = [255, 0, 0, 255], clear: [UInt8] = [0, 0, 0, 0]
        let whiteLogo = try image(foreground: white, background: clear)
        XCTAssertNotNil(ChannelLogoContrast.backdrop(for: whiteLogo, on: .light))
        XCTAssertNil(ChannelLogoContrast.backdrop(for: whiteLogo, on: .dark))
        let rect = ChannelLogoContrast.backdropRect(for: whiteLogo, in: CGSize(width: 128, height: 64))
        XCTAssertLessThan(rect.width, 90)
        XCTAssertLessThan(rect.height, 48)
        XCTAssertGreaterThan(rect.width, 60)
        XCTAssertGreaterThan(rect.height, 28)
        XCTAssertEqual(rect.midX, 64, accuracy: 3)
        XCTAssertEqual(rect.midY, 32, accuracy: 3)
        let blackLogo = try image(foreground: black, background: clear)
        XCTAssertNil(ChannelLogoContrast.backdrop(for: blackLogo, on: .light))
        XCTAssertNotNil(ChannelLogoContrast.backdrop(for: blackLogo, on: .dark))
        for ink: [UInt8] in [[0, 68, 145, 255], [0, 95, 106, 255], [0, 109, 184, 255]] {
            let logo = try image(foreground: ink, background: clear)
            XCTAssertNil(ChannelLogoContrast.backdrop(for: logo, on: .light))
            XCTAssertNotNil(ChannelLogoContrast.backdrop(for: logo, on: .dark))
        }
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertNil(ChannelLogoContrast.backdrop(for: try image(foreground: red, background: clear), on: scheme))
            XCTAssertNil(ChannelLogoContrast.backdrop(for: try image(foreground: black, background: white), on: scheme))
            XCTAssertNil(ChannelLogoContrast.backdrop(for: try image(foreground: clear, background: clear), on: scheme))
        }
    }
}
