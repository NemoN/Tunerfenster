import AppKit
import SwiftUI

/// Cache the logo's visible bounds and the appearance in which it needs a backing.
@MainActor
enum ChannelLogoContrast {
    private struct Analysis {
        let lowContrastScheme: ColorScheme?
        let visibleBounds: CGRect
    }
    private final class CachedAnalysis: NSObject {
        let value: Analysis
        init(_ value: Analysis) { self.value = value }
    }
    private static let results = NSMapTable<NSImage, CachedAnalysis>.weakToStrongObjects()
    private static let sidebarResults = NSMapTable<NSImage, CachedAnalysis>.weakToStrongObjects()
    static func backdrop(for image: NSImage, on scheme: ColorScheme) -> NSColor? {
        guard analysis(for: image).lowContrastScheme == scheme else { return nil }
        return NSColor(white: scheme == .dark ? 0.84 : 0.4, alpha: 1)
    }

    static func sidebar(for image: NSImage, on scheme: ColorScheme) -> (bounds: CGRect, needsBacking: Bool) {
        let result = analysis(for: image, sidebar: true)
        return (result.visibleBounds, result.lowContrastScheme == scheme)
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

    private static func analysis(for image: NSImage, sidebar: Bool = false) -> Analysis {
        let cache = sidebar ? sidebarResults : results
        if let cached = cache.object(forKey: image) { return cached.value }
        let result = analyze(image, sidebar: sidebar)
        cache.setObject(CachedAnalysis(result), forKey: image)
        return result
    }

    private static func analyze(_ image: NSImage, sidebar: Bool) -> Analysis {
        let empty = Analysis(lowContrastScheme: nil, visibleBounds: .zero)
        var rect = NSRect(origin: .zero, size: image.size)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return empty }
        let side = sidebar ? 64 : 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return empty }
        var transparent = 0, totalWeight = 0.0, brightWeight = 0.0, darkWeight = 0.0
        var edgeWeight = 0.0, brightEdge = 0.0, darkEdge = 0.0
        var minX = side, minY = side, maxX = -1, maxY = -1
        // Use linear sRGB for dark ink so saturated blue and bright red remain distinguishable.
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        for pixel in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[pixel + 3])
            if alpha < 25 { transparent += 1 }
            guard alpha >= 16 else { continue }
            let x = (pixel / 4) % side, y = (pixel / 4) / side
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
            let red = Double(pixels[pixel]) / alpha
            let green = Double(pixels[pixel + 1]) / alpha
            let blue = Double(pixels[pixel + 2]) / alpha
            let brightness = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
            totalWeight += alpha
            if brightness >= 0.82 { brightWeight += alpha }
            // Roughly 3:1 against the dark panel. Include a small margin for thin, antialiased strokes.
            if luminance <= 0.16 { darkWeight += alpha }

            // Count lettering against transparency separately from ink inside a solid emblem.
            guard sidebar else { continue }
            let a = pixel + 3
            if (x > 0 && pixels[a - 4] < 25) || (x + 1 < side && pixels[a + 4] < 25)
                || (y > 0 && pixels[a - side * 4] < 25) || (y + 1 < side && pixels[a + side * 4] < 25) {
                edgeWeight += alpha
                if brightness >= 0.76 { brightEdge += alpha }
                if luminance <= 0.16 { darkEdge += alpha }
            }
        }
        guard totalWeight > 0 else { return empty }
        // SwiftUI offsets use the sampled bitmap's top-left origin. Preserve the existing
        // bottom-left coordinates for the other artwork and AppKit backdrops.
        let originY = sidebar ? minY : side - maxY - 1
        let bounds = CGRect(x: CGFloat(minX) / CGFloat(side), y: CGFloat(originY) / CGFloat(side),
                            width: CGFloat(maxX - minX + 1) / CGFloat(side), height: CGFloat(maxY - minY + 1) / CGFloat(side))
        var scheme: ColorScheme?
        if transparent >= side * side / 20 {
            if brightWeight / totalWeight >= 0.7 { scheme = .light }
            else if darkWeight / totalWeight >= 0.7 { scheme = .dark }
            else if edgeWeight > 0 {
                let coverage = totalWeight / (255 * Double((maxX - minX + 1) * (maxY - minY + 1)))
                if brightEdge / edgeWeight >= 0.35 && coverage < 0.7 { scheme = .light }
                else if darkEdge / edgeWeight >= 0.55 && darkWeight / totalWeight >= 0.45 { scheme = .dark }
            }
        }
        return Analysis(lowContrastScheme: scheme, visibleBounds: bounds)
    }
}

struct ChannelLogoArtwork: View {
    @Environment(\.colorScheme) private var colorScheme
    let image: NSImage
    @AppStorage("channelLogoPercent") private var size = 100.0

    var body: some View {
        Image(nsImage: image).resizable().scaledToFit()
            .background {
                if let backing = ChannelLogoContrast.backdrop(for: image, on: colorScheme) {
                    GeometryReader { geometry in
                        let rect = ChannelLogoContrast.backdropRect(for: image, in: geometry.size)
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: backing))
                            .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                    }
                }
            }
            .scaleEffect(min(115, max(65, size)) / 100)
    }
}
