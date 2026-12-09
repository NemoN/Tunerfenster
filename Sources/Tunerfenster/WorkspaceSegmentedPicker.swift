import SwiftUI
import AppKit

struct WorkspaceSegmentedPicker<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    var symbol: (Value) -> String? = { _ in nil }
    let label: (Value) -> String

    var body: some View {
        NativeSegments(title: title, values: values, selection: $selection, label: label)
            .overlay {
                // Match the native equal-width hit regions. AppKit owns input, focus and accessibility.
                HStack(spacing: 0) {
                    ForEach(values.indices, id: \.self) { index in
                        let value = values[index]
                        let selected = value == selection
                        HStack(spacing: 7) {
                            if let icon = symbol(value) {
                                Image(systemName: icon)
                            }
                            Text(label(value))
                        }
                            .font(.system(size: 14, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .foregroundStyle(Color(nsColor: selected ? WorkspacePalette.selectionText : WorkspacePalette.ink))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background { if selected { WorkspaceSelectionBackground(fill: WorkspacePalette.tab) } }
                            .overlay(alignment: .leading) {
                                if index > 0, !selected, values[index - 1] != selection { WorkspaceSegmentDivider() }
                            }
                    }
                }
                .workspaceSegments().allowsHitTesting(false).accessibilityHidden(true)
            }
            .frame(height: 33)
    }
}

private struct NativeSegments<Value: Hashable>: NSViewRepresentable {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.trackingMode = .selectOne
        control.segmentStyle = .rounded
        control.segmentDistribution = .fillEqually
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
        let selected = values.firstIndex(of: selection) ?? -1
        if control.selectedSegment != selected { control.selectedSegment = selected }
        control.setAccessibilityLabel(title)
        control.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: 33)
    }

    final class Coordinator: NSObject {
        var picker: NativeSegments
        init(_ picker: NativeSegments) { self.picker = picker }

        @objc func selectSegment(_ sender: NSSegmentedControl) {
            guard picker.values.indices.contains(sender.selectedSegment) else { return }
            picker.selection = picker.values[sender.selectedSegment]
        }
    }
}
