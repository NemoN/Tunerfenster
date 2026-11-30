import SwiftUI

/// Locates a SwiftUI control in its own window, including nested hosting controllers.
final class WindowAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct WindowAnchor: NSViewRepresentable {
    let attach: (NSView) -> Void
    func makeNSView(context: Context) -> WindowAnchorView {
        let view = WindowAnchorView()
        DispatchQueue.main.async { attach(view) }
        return view
    }
    func updateNSView(_ view: WindowAnchorView, context: Context) {
        DispatchQueue.main.async { attach(view) }
    }
}
