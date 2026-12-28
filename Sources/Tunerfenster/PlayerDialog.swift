import SwiftUI

enum PlayerDialogStyle {
    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: WorkspacePalette.pair(light, dark))
    }

    static let activeButton = color(0x303238, 0x303238)
    static let activeIcon = color(0x91C5FF, 0x91C5FF)
    static let surface = color(0xFCFCFD, 0x26272A)
    static let border = Color(nsColor: WorkspacePalette.pair(0xC2C6CB, 0x53555B, contrastLight: 0x70747A, contrastDark: 0xA9AEB7))
    static let ink = color(0x18191B, 0xF5F6F7)
    static let note = color(0x565C66, 0xC1C4CC)
    static let rule = color(0xDEDFE3, 0x414348)
    static let accent = color(0x0067CF, 0x69B2FF)
    static let meter = color(0x087CF3, 0x5FAEFF)
    static let rail = color(0xE2E5E9, 0x494B52)
    static let selection = color(0xEAF2FE, 0x254569)
    static let selectedText = color(0x004DA6, 0xE2F1FF)
    static let hover = color(0xEDEDEF, 0x383A40)
    static let well = color(0xF0F1F3, 0x393B40)
    static let field = color(0xFFFFFF, 0x393B40)
    static let fieldBorder = color(0xCFD1D6, 0x55575D)
}

struct PlayerDialogHeader: View {
    let title: String
    let icon: String
    let close: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PlayerDialogStyle.accent)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PlayerDialogStyle.note)
                        .frame(width: 21, height: 21)
                        .background(PlayerDialogStyle.well, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("close"))
                .padding(.trailing, -3)
            }
        }
        .frame(minHeight: 22)
    }
}

/// A single filled outline keeps the arrow and the body opaque, including over video.
struct PlayerDialogShape: Shape {
    static let arrow: CGFloat = 10
    let tip: CGFloat
    let above: Bool

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let x = min(max(tip, rect.minX + 24), rect.maxX - 24)
        let bottom = rect.maxY - Self.arrow
        let r: CGFloat = 13
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                 tangent2End: CGPoint(x: rect.maxX, y: bottom), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: bottom),
                 tangent2End: CGPoint(x: x + 10, y: bottom), radius: r)
        p.addLine(to: CGPoint(x: x + 10, y: bottom))
        p.addLine(to: CGPoint(x: x + 2, y: bottom + 8))
        p.addQuadCurve(to: CGPoint(x: x - 2, y: bottom + 8), control: CGPoint(x: x, y: bottom + 10))
        p.addLine(to: CGPoint(x: x - 10, y: bottom))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: bottom),
                 tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                 tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        p.closeSubpath()
        return above ? p : p.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.midY * 2))
    }
}

struct PlayerDialogScrollTarget: PreferenceKey {
    static var defaultValue: Int32? { nil }
    static func reduce(value: inout Int32?, nextValue: () -> Int32?) {
        value = nextValue() ?? value
    }
}

struct PlayerDialogSurface<Content: View>: View {
    let tip: CGFloat
    let above: Bool
    var resize: (CGFloat) -> Void
    @ViewBuilder let content: () -> Content
    @ObservedObject private var language = LanguageStore.shared

    var body: some View {
        let shape = PlayerDialogShape(tip: tip, above: above)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        resize(ceil(height) + PlayerDialogShape.arrow)
                    }
            }
            .onPreferenceChange(PlayerDialogScrollTarget.self) { target in
                if let target { proxy.scrollTo(target) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(above ? .bottom : .top, PlayerDialogShape.arrow)
        .background(shape.fill(PlayerDialogStyle.surface))
        .clipShape(shape)
        .overlay { shape.stroke(PlayerDialogStyle.border, lineWidth: 1).allowsHitTesting(false) }
        .foregroundStyle(PlayerDialogStyle.ink)
        .tint(PlayerDialogStyle.accent)
        .font(.system(size: 13))
        .environment(\.locale, language.language.locale)
    }
}
