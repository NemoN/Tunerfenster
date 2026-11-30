import SwiftUI

/// Wrap controls at their ideal widths. A longer status or error can use a full row.
struct GuideFilterLayout: Layout {
    struct Cache { var sizes: [CGSize] }
    private let spacing: CGFloat = 8

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        positions(width: proposal.width ?? .infinity, subviews: subviews, sizes: cache.sizes).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let frames = positions(width: bounds.width, subviews: subviews, sizes: cache.sizes).frames
        for (index, view) in subviews.enumerated() {
            let frame = frames[index]
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func positions(width: CGFloat, subviews: Subviews, sizes: [CGSize]) -> (size: CGSize, frames: [CGRect]) {
        var frames = [CGRect]()
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for (index, ideal) in sizes.enumerated() {
            let size = ideal.width > width ? subviews[index].sizeThatFits(.init(width: width, height: nil)) : ideal
            if x > 0 && x + size.width > width {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), frames)
    }
}
