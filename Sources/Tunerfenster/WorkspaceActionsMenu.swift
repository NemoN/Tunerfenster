import SwiftUI

/// Build one native menu per click. Status polling can update the toolbar while AppKit tracks a submenu.
struct WorkspaceActionsMenu: NSViewRepresentable {
    let makeMenu: () -> NSMenu

    final class Button: NSButton {
        var makeMenu: (() -> NSMenu)?
        @objc func showActions() {
            makeMenu?().popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.minY - 2), in: self)
        }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button()
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        button.target = button
        button.action = #selector(Button.showActions)
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.makeMenu = makeMenu
        button.toolTip = L10n.text("moreActions")
        button.setAccessibilityLabel(L10n.text("moreActions"))
    }
}

private final class WorkspaceMenuItem: NSMenuItem {
    var performAction: (() -> Void)?
    @objc func invoke() { performAction?() }
}

extension NSMenu {
    func addAction(_ title: String, selected: Bool = false, perform: @escaping () -> Void) {
        let item = WorkspaceMenuItem(title: title, action: #selector(WorkspaceMenuItem.invoke), keyEquivalent: "")
        item.performAction = perform
        item.target = item
        item.state = selected ? .on : .off
        addItem(item)
    }

    func addSubmenu(_ title: String) -> NSMenu {
        let item = addItem(withTitle: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        return menu
    }
}
