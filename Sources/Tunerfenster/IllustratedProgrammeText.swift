import SwiftUI

/// TextKit keeps a single selectable paragraph flow beside the artwork and across its full width below.
struct IllustratedProgrammeText: NSViewRepresentable {
    let image: CGImage
    let text: String

    func makeNSView(context: Context) -> Content { Content() }
    func updateNSView(_ view: Content, context: Context) { view.update(image: image, text: text) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Content, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.measuredHeight(for: width))
    }

    final class Content: NSView {
        override var isFlipped: Bool { true }
        private let artwork = NSImageView()
        private let textView = NSTextView(usingTextLayoutManager: false)
        private let measuringContainer = NSTextContainer()
        private let measuringManager = NSLayoutManager()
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
            textView.isVerticallyResizable = false
            textView.isHorizontallyResizable = false
            textView.textContainerInset = .zero
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.heightTracksTextView = false
            // SwiftUI can probe several widths in one pass. Only the detached
            // layout manager sees those proposals. The displayed text keeps its selection and frame.
            measuringContainer.lineFragmentPadding = 0
            measuringManager.addTextContainer(measuringContainer)
            textView.textStorage?.addLayoutManager(measuringManager)
        }

        required init?(coder: NSCoder) { nil }

        func update(image: CGImage, text: String) {
            let label = L10n.text("programmeImage")
            if artwork.accessibilityLabel() != label { artwork.setAccessibilityLabel(label) }
            guard source !== image || textView.string != text else { return }
            if source !== image {
                source = image
                artwork.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
            }
            if textView.string != text {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 2
                textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
                ]))
            }
            needsLayout = true
        }

        private func frames(for width: CGFloat, container: NSTextContainer, manager: NSLayoutManager) -> (artwork: CGRect, text: CGRect) {
            guard width > 0, let source else { return (.zero, .zero) }
            let beside = width >= 390
            let maximumWidth = beside ? min(300, width * 0.38) : width
            let scale = min(maximumWidth / CGFloat(source.width), 200 / CGFloat(source.height))
            let size = CGSize(width: floor(CGFloat(source.width) * scale), height: floor(CGFloat(source.height) * scale))
            let exclusion = CGRect(x: 0, y: 0, width: size.width + 14, height: size.height + 6)
            if container.size.width != width { container.size = CGSize(width: width, height: .greatestFiniteMagnitude) }
            if beside && container.exclusionPaths.first?.bounds != exclusion {
                container.exclusionPaths = [NSBezierPath(rect: exclusion)]
            } else if !beside && !container.exclusionPaths.isEmpty { container.exclusionPaths = [] }
            manager.ensureLayout(for: container)
            let textHeight = ceil(manager.usedRect(for: container).height)
            let origin = beside ? 0 : size.height + 8
            return (CGRect(origin: .zero, size: size), CGRect(x: 0, y: origin, width: width, height: textHeight))
        }

        func measuredHeight(for width: CGFloat) -> CGFloat {
            let result = frames(for: width, container: measuringContainer, manager: measuringManager)
            return max(result.artwork.maxY, result.text.maxY)
        }

        override func layout() {
            super.layout()
            guard let container = textView.textContainer, let manager = textView.layoutManager else { return }
            let result = frames(for: bounds.width, container: container, manager: manager)
            if artwork.frame != result.artwork { artwork.frame = result.artwork }
            if textView.frame != result.text { textView.frame = result.text }
        }
    }
}
