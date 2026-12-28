import AppKit
import SwiftUI

/// Keep the status item installed, but only host the guide and poll the DVR while the popover is open.
@MainActor
final class TVMenuController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let fleet: ServerFleet
    private let watch: (String, String, Bool) -> Bool

    init(fleet: ServerFleet, watch: @escaping (String, String, Bool) -> Bool) {
        self.fleet = fleet
        self.watch = watch
        super.init()
        item.button?.image = NSImage(systemSymbolName: "tv", accessibilityDescription: nil)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        localize()
        popover.behavior = .transient
        popover.delegate = self
    }

    func localize() {
        let title = L10n.text("tvMenuTitle")
        item.button?.toolTip = title
        item.button?.setAccessibilityLabel(title)
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        let menu = TVMenuView(fleet: fleet, tvWindows: fleet.tvWindows, dismiss: { [weak self] in
            self?.popover.performClose(nil)
        }) { [weak self] channel, server, inMiniPlayer in
            guard let self, watch(channel, server, inMiniPlayer) else { return false }
            popover.performClose(nil)
            return true
        }
        popover.contentViewController = NSHostingController(rootView: menu)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }
}
