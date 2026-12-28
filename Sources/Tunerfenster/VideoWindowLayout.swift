import SwiftUI

enum VideoWindowLayout {
    static func fit(frame: CGRect, video: CGSize, ratio: Double, screen: CGRect, minimum: CGSize) -> CGRect {
        guard ratio.isFinite, ratio > 0, video.width > 0, video.height > 0 else { return frame }
        let chrome = CGSize(width: frame.width - video.width, height: frame.height - video.height)
        let width = min(screen.width - chrome.width, (screen.height - chrome.height) * ratio,
                        max(minimum.width - chrome.width, (minimum.height - chrome.height) * ratio, video.width))
        guard width > 0 else { return frame }
        let size = CGSize(width: width + chrome.width, height: width / ratio + chrome.height)
        return CGRect(x: max(screen.minX, min(frame.minX, screen.maxX - size.width)),
                      y: max(screen.minY, min(frame.maxY - size.height, screen.maxY - size.height)),
                      width: size.width, height: size.height).integral
    }
}

struct WorkspaceLayout {
    let factor: CGFloat
    let minimum: CGSize

    init(mode: ViewingMode, zoom: Int) {
        factor = CGFloat(min(135, max(80, zoom))) / 100
        // At high zoom the split panes still need their minimum widths *before* scaling.
        // Leave room for both toolbars and the status bar above the shortest usable detail pane.
        let split = mode == .epg || mode == .recordings
        let contentWidth: CGFloat = split ? 660 : 580
        minimum = CGSize(width: max(split ? 700 : 580, ceil(contentWidth * factor)),
                         height: max(460, ceil(400 * factor)))
    }
}

struct WorkspaceScale: ViewModifier {
    let mode: ViewingMode
    @AppStorage("workspaceZoom") private var zoom = 100
    func body(content: Content) -> some View {
        let layout = WorkspaceLayout(mode: mode, zoom: zoom)
        let factor = layout.factor
        GeometryReader { proxy in
            content.frame(width: proxy.size.width / factor, height: proxy.size.height / factor)
                .scaleEffect(factor, anchor: .topLeading)
        }
        .frame(minWidth: layout.minimum.width, minHeight: layout.minimum.height)
    }
}

extension Notification.Name {
    static let toggleTVInspector = Notification.Name("toggleTVInspector")
}
