import AppKit
import SwiftUI

struct PlayerDialogPlacement {
    let width: CGFloat
    let x: CGFloat
    let edge: CGFloat
    let tip: CGFloat
    let above: Bool
    let maximumHeight: CGFloat

    init(anchor: CGRect, parent: CGRect, screen: CGRect, width: CGFloat) {
        let safe = screen.insetBy(dx: 8, dy: 8)
        let bounds = parent.insetBy(dx: 10, dy: 0).intersection(safe)
        let area = bounds.width >= width ? bounds : safe
        self.width = min(width, area.width)
        x = round(max(area.minX, min(anchor.midX - self.width / 2, area.maxX - self.width)))
        tip = anchor.midX - x
        let up = anchor.maxY + 9
        let down = anchor.minY - 9
        let topRoom = safe.maxY - up
        let bottomRoom = down - safe.minY
        above = topRoom >= 370 || topRoom >= bottomRoom
        edge = above ? up : down
        maximumHeight = min(480, max(1, above ? topRoom : bottomRoom))
    }

    func frame(height: CGFloat) -> CGRect {
        let h = min(maximumHeight, ceil(height))
        return CGRect(x: x, y: above ? edge : edge - h, width: width, height: h)
    }
}

/// NSPopover adds a material around the content and its arrow. The child panel
/// supplies only the window, while PlayerDialogSurface draws the entire outline.
final class PlayerDialogPanel: NSPanel {
    var handleKey: ((NSEvent) -> Bool)?
    var dismissDialog: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if event.keyCode == 53 { dismissDialog?(); return }
            if handleKey?(event) == true { return }
        }
        super.sendEvent(event)
    }
}

@MainActor
final class PlayerDialogPresenter: ObservableObject {
    weak var anchor: NSView?
    private(set) var panel: NSPanel?
    private var monitor: Any?
    private var observers = [NSObjectProtocol]()
    private weak var controller: PlaybackWindow?
    private let id = UUID()
    private var presentation: Binding<Bool>?

    func show<Content: View>(width: CGFloat, controller: PlaybackWindow?, presented: Binding<Bool>, content: Content) {
        guard panel == nil else { return }
        guard let anchor, let parent = anchor.window, let screen = parent.screen else {
            presented.wrappedValue = false
            return
        }
        let rect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let placement = PlayerDialogPlacement(anchor: rect, parent: parent.frame, screen: screen.visibleFrame, width: width)
        let panel = PlayerDialogPanel(contentRect: placement.frame(height: 180),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.level = parent.level
        // Only the area outside the rounded outline is clear.
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.dismissDialog = { [weak self] in self?.close() }
        let surface = PlayerDialogSurface(tip: placement.tip, above: placement.above, resize: { [weak panel] height in
            guard let panel, height > PlayerDialogShape.arrow else { return }
            let frame = placement.frame(height: height)
            if frame != panel.frame { panel.setFrame(frame, display: true) }
        }) { content }
        let host = NSHostingView(rootView: surface.modifier(WindowAppearance()))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        self.controller = controller
        presentation = presented
        controller?.panelOpened(id: id, presentation: presented)
        if controller?.fullScreen == true { controller?.controls.interact(true) }
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak panel, weak anchor] event in
            guard let panel, event.window !== panel, event.window?.parent !== panel else { return event }
            // Let the original button toggle its own presentation on mouse-up.
            if event.type == .leftMouseDown, let anchor, anchor.window === event.window,
               anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) { return event }
            self?.close()
            return event
        }
        for name in [NSWindow.willCloseNotification, NSWindow.didResizeNotification, NSWindow.willMiniaturizeNotification,
                     NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
                     NSApplication.didResignActiveNotification] {
            let object: AnyObject? = name == NSApplication.didResignActiveNotification ? nil : parent
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
        controller?.panelClosed(id: id)
        if controller?.fullScreen == true { controller?.controls.interact(false) }
        controller = nil
        if presentation?.wrappedValue == true { presentation?.wrappedValue = false }
        presentation = nil
    }
}

private struct PlayerDialogModifier<Dialog: View>: ViewModifier {
    @Binding var presented: Bool
    let width: CGFloat
    let controller: PlaybackWindow?
    @ViewBuilder let dialog: () -> Dialog
    @StateObject private var presenter = PlayerDialogPresenter()

    func body(content: Content) -> some View {
        content
            .background(WindowAnchor { presenter.anchor = $0 })
            .onChange(of: presented) { _, shown in
                if shown {
                    presenter.show(width: width, controller: controller, presented: $presented, content: dialog())
                } else {
                    presenter.close()
                }
            }
            .onDisappear { presenter.close() }
    }
}

extension View {
    func playerDialog<Dialog: View>(isPresented: Binding<Bool>, width: CGFloat, controller: PlaybackWindow? = nil,
                                   @ViewBuilder content: @escaping () -> Dialog) -> some View {
        modifier(PlayerDialogModifier(presented: isPresented, width: width, controller: controller, dialog: content))
    }
}
