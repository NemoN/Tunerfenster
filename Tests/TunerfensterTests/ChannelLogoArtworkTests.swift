import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

final class ChannelLogoArtworkTests: XCTestCase {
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
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertNil(ChannelLogoContrast.backdrop(for: try image(foreground: red, background: clear), on: scheme))
            XCTAssertNil(ChannelLogoContrast.backdrop(for: try image(foreground: black, background: white), on: scheme))
            XCTAssertNil(ChannelLogoContrast.backdrop(for: try image(foreground: clear, background: clear), on: scheme))
        }
    }
}
