import SwiftUI

/// TextKit keeps a single selectable paragraph flow beside the artwork and across its full width below.
struct IllustratedProgrammeText: NSViewRepresentable {
    let image: CGImage
    let text: String

    func makeNSView(context: Context) -> Content { Content() }
    func updateNSView(_ view: Content, context: Context) { view.update(image: image, text: text) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Content, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.arrange(width: width))
    }

    final class Content: NSView {
        override var isFlipped: Bool { true }
        private let artwork = NSImageView()
        private let textView = NSTextView(usingTextLayoutManager: false)
        private var source: CGImage?

        init() {
            super.init(frame: .zero)
            artwork.wantsLayer = true
            artwork.layer?.cornerRadius = 6
            artwork.layer?.masksToBounds = true
            artwork.imageScaling = .scaleProportionallyUpOrDown
            addSubview(textView)
            addSubview(artwork)
            textView.drawsBackground = false
            textView.isEditable = false
            textView.isSelectable = true
            textView.textContainerInset = .zero
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.heightTracksTextView = false
        }

        required init?(coder: NSCoder) { nil }

        func update(image: CGImage, text: String) {
            if source !== image {
                source = image
                artwork.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
            }
            artwork.setAccessibilityLabel(L10n.text("programmeImage"))
            if textView.string != text {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 2
                textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
                ]))
            }
            needsLayout = true
        }

        @discardableResult func arrange(width: CGFloat) -> CGFloat {
            guard width > 0, let source, let container = textView.textContainer,
                  let manager = textView.layoutManager else { return 0 }
            let beside = width >= 390
            let maximumWidth = beside ? min(300, width * 0.38) : width
            let scale = min(maximumWidth / CGFloat(source.width), 200 / CGFloat(source.height))
            let size = CGSize(width: floor(CGFloat(source.width) * scale), height: floor(CGFloat(source.height) * scale))
            artwork.frame = CGRect(origin: .zero, size: size)
            let exclusion = CGRect(x: 0, y: 0, width: size.width + 14, height: size.height + 6)
            if container.size.width != width { container.size = CGSize(width: width, height: .greatestFiniteMagnitude) }
            if beside && container.exclusionPaths.first?.bounds != exclusion {
                container.exclusionPaths = [NSBezierPath(rect: exclusion)]
            } else if !beside && !container.exclusionPaths.isEmpty { container.exclusionPaths = [] }
            manager.ensureLayout(for: container)
            let textHeight = ceil(manager.usedRect(for: container).height)
            let origin = beside ? 0 : size.height + 8
            textView.frame = CGRect(x: 0, y: origin, width: width, height: textHeight)
            return max(size.height, origin + textHeight)
        }

        override func layout() {
            super.layout()
            arrange(width: bounds.width)
        }
    }
}
