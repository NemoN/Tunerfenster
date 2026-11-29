import SwiftUI
import AppKit

/// The AppKit control exposes the selected bezel color while handling keyboard focus and VoiceOver.
struct WorkspaceSegmentedPicker<Value: Hashable>: NSViewRepresentable {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.trackingMode = .selectOne
        control.segmentStyle = .rounded
        control.segmentDistribution = .fill
        control.selectedSegmentBezelColor = WorkspacePalette.tab
        control.controlSize = .large
        control.font = .systemFont(ofSize: 14, weight: .medium)
        control.target = context.coordinator
        control.action = #selector(Coordinator.selectSegment(_:))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.picker = self
        if control.segmentCount != values.count { control.segmentCount = values.count }
        for (index, value) in values.enumerated() {
            let text = label(value)
            if control.label(forSegment: index) != text { control.setLabel(text, forSegment: index) }
        }
        control.selectedSegment = values.firstIndex(of: selection) ?? -1
        control.setAccessibilityLabel(title)
        control.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: 34)
    }

    final class Coordinator: NSObject {
        var picker: WorkspaceSegmentedPicker
        init(_ picker: WorkspaceSegmentedPicker) { self.picker = picker }

        @objc func selectSegment(_ sender: NSSegmentedControl) {
            guard picker.values.indices.contains(sender.selectedSegment) else { return }
            picker.selection = picker.values[sender.selectedSegment]
        }
    }
}
