import AppKit
import SwiftUI

/// Detect light artwork once per cached image, not while scrolling the guide.
@MainActor
enum ChannelLogoContrast {
    private struct Analysis {
        let needsBackdrop: Bool
        let visibleBounds: CGRect
    }
    private final class CachedAnalysis: NSObject {
        let value: Analysis
        init(_ value: Analysis) { self.value = value }
    }
    private static let results = NSMapTable<NSImage, CachedAnalysis>.weakToStrongObjects()
    static let backdrop = NSColor(white: 0.4, alpha: 1)

    static func needsBackdrop(_ image: NSImage) -> Bool {
        analysis(for: image).needsBackdrop
    }

    static func backdropRect(for image: NSImage, in size: CGSize) -> CGRect {
        guard image.size.width > 0, image.size.height > 0, size.width > 0, size.height > 0 else { return .zero }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2)
        let visible = analysis(for: image).visibleBounds
        let rect = CGRect(x: origin.x + visible.minX * fitted.width, y: origin.y + visible.minY * fitted.height,
                          width: visible.width * fitted.width, height: visible.height * fitted.height)
        return rect.insetBy(dx: -1.5, dy: -1.5).intersection(CGRect(origin: .zero, size: size))
    }

    private static func analysis(for image: NSImage) -> Analysis {
        if let cached = results.object(forKey: image) { return cached.value }
        let result = analyze(image)
        results.setObject(CachedAnalysis(result), forKey: image)
        return result
    }

    private static func analyze(_ image: NSImage) -> Analysis {
        let empty = Analysis(needsBackdrop: false, visibleBounds: .zero)
        var rect = NSRect(origin: .zero, size: image.size)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return empty }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return empty }
        var transparent = 0, totalWeight = 0.0, brightWeight = 0.0
        var minX = side, minY = side, maxX = -1, maxY = -1
        for pixel in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[pixel + 3])
            if alpha < 25 { transparent += 1 }
            guard alpha >= 16 else { continue }
            let x = (pixel / 4) % side, y = (pixel / 4) / side
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
            let brightness = (0.2126 * Double(pixels[pixel]) + 0.7152 * Double(pixels[pixel + 1]) +
                              0.0722 * Double(pixels[pixel + 2])) / alpha
            totalWeight += alpha
            if brightness >= 0.82 { brightWeight += alpha }
        }
        guard totalWeight > 0 else { return empty }
        let bounds = CGRect(x: CGFloat(minX) / CGFloat(side), y: 1 - CGFloat(maxY + 1) / CGFloat(side),
                            width: CGFloat(maxX - minX + 1) / CGFloat(side), height: CGFloat(maxY - minY + 1) / CGFloat(side))
        return Analysis(needsBackdrop: transparent >= side * side / 20 && brightWeight / totalWeight >= 0.7,
                        visibleBounds: bounds)
    }
}

struct ChannelLogoArtwork: View {
    @Environment(\.colorScheme) private var colorScheme
    let image: NSImage

    var body: some View {
        let backing = colorScheme == .light && ChannelLogoContrast.needsBackdrop(image)
        Image(nsImage: image).resizable().scaledToFit()
            .background {
                if backing {
                    GeometryReader { geometry in
                        let rect = ChannelLogoContrast.backdropRect(for: image, in: geometry.size)
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: ChannelLogoContrast.backdrop))
                            .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                    }
                }
            }
    }
}
