import SwiftUI

/// Fit the visible mark, keeping the server's original image and aspect ratio.
struct TVChannelLogoLayout {
    let imageSize: CGSize
    let offset: CGSize
    let markSize: CGSize

    init(image: CGSize, bounds: CGRect, compact: Bool, backed: Bool, percent: Double) {
        guard image.width > 0, image.height > 0 else {
            imageSize = .zero
            markSize = .zero
            offset = .zero
            return
        }
        let visible = bounds.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : bounds
        let factor = min(115, max(65, percent)) / 100
        let width = min(64 * factor, backed ? 63 : 70)
        let height = min((compact ? 26 : 40) * factor, (compact ? 29 : 46) - (backed ? 3 : 0))
        let scale = min(width / (image.width * visible.width), height / (image.height * visible.height))
        imageSize = CGSize(width: image.width * scale, height: image.height * scale)
        markSize = CGSize(width: imageSize.width * visible.width, height: imageSize.height * visible.height)
        offset = CGSize(width: (0.5 - visible.midX) * imageSize.width, height: (0.5 - visible.midY) * imageSize.height)
    }
}

struct TVChannelLogo: View {
    @Environment(\.workspaceAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @AppStorage("channelLogoPercent") private var percent = 100.0
    @State private var hovered = false
    let image: NSImage
    let active: Bool
    let compact: Bool

    var body: some View {
        let info = ChannelLogoContrast.sidebar(for: image, on: scheme)
        let lightSelection = active && info.needsBacking && scheme == .dark
        let backed = info.needsBacking && !lightSelection
        let layout = TVChannelLogoLayout(image: image.size, bounds: info.bounds, compact: compact,
                                         backed: info.needsBacking, percent: percent)
        Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: layout.imageSize.width, height: layout.imageSize.height)
            .offset(layout.offset)
            .frame(width: layout.markSize.width, height: layout.markSize.height)
            .background {
                if backed {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(white: scheme == .dark ? 0.94 : 0.33))
                        .padding(.horizontal, -3).padding(.vertical, -1.5)
                }
            }
            .frame(maxWidth: .infinity).frame(height: compact ? 32 : 50)
            .background {
                if lightSelection {
                    Color(nsColor: accent.workspace.link).overlay(Color.white.opacity(0.5))
                } else if active {
                    Color(nsColor: accent.workspace.selection)
                } else if hovered {
                    Color.primary.opacity(0.06)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(Color(nsColor: lightSelection ? accent.workspace.button : accent.workspace.outline))
                        .frame(width: 2.5, height: 15).padding(.leading, 1.5)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .accessibilityHidden(true)
    }
}
