import AppKit
import SwiftUI

/// Owns the initial first responder for the separate search window.
struct GlobalSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusRequest: UUID
    let move: (Int) -> Bool
    let submit: (GlobalSearch.Action) -> Bool
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.stringValue = text
        field.placeholderString = placeholder
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.preferredFont(forTextStyle: .title3)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setAccessibilityIdentifier("globalSearchQuery")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let newFocus = context.coordinator.view.focusRequest != focusRequest
        context.coordinator.view = self
        field.placeholderString = placeholder
        if field.stringValue != text { field.stringValue = text }
        if newFocus { field.focusWhenKey() }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var view: GlobalSearchField

        init(_ view: GlobalSearchField) { self.view = view }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { view.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)): return view.move(-1)
            case #selector(NSResponder.moveDown(_:)): return view.move(1)
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                 #selector(NSResponder.insertLineBreak(_:)):
                let modifiers = NSApp.currentEvent?.modifierFlags.intersection([.command, .control, .option, .shift]) ?? []
                switch modifiers {
                case []: return view.submit(.play)
                case .shift: return view.submit(.schedule)
                case .option: return view.submit(.miniPlayer)
                default: return false
                }
            case #selector(NSResponder.cancelOperation(_:)):
                view.cancel()
                return true
            default: return false
            }
        }
    }

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            guard let window else { return }
            window.initialFirstResponder = self
            center.addObserver(self, selector: #selector(windowBecameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: window)
            focusWhenKey()
        }

        @objc private func windowBecameKey(_ notification: Notification) { focusWhenKey() }

        func focusWhenKey() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.isKeyWindow else { return }
                if let editor = self.currentEditor(), window.firstResponder === editor { return }
                window.makeFirstResponder(self)
            }
        }
    }
}
