import SwiftUI
import AppKit

struct WorkspaceSegmentedPicker<Value: Hashable>: View {
    @Environment(\.workspaceAccent) private var accent
    let title: String
    let values: [Value]
    @Binding var selection: Value
    var symbol: (Value) -> String? = { _ in nil }
    var count: ((Value) -> String?)? = nil
    let label: (Value) -> String

    var body: some View {
        let titles = values.map(label)
        let counts = values.map { count?($0) }
        let labels = titles.indices.map { index in
            titles[index] + (counts[index].map { "  " + $0 } ?? "")
        }
        let required = counts.contains(where: { $0 != nil }) ? WorkspaceSegmentLayout.singleLineWidth(labels) : 0
        NativeSegments(title: title, values: values, selection: $selection, labels: labels)
            .overlay {
                // AppKit owns input, focus and accessibility. Keep its equal-width hit regions
                // even when a long title forces all counts onto a second line.
                GeometryReader { proxy in
                    let stacked = proxy.size.width < required
                    HStack(spacing: 0) {
                        ForEach(values.indices, id: \.self) { index in
                            let value = values[index]
                            let selected = value == selection
                            HStack(spacing: 7) {
                                if let icon = symbol(value) { Image(systemName: icon) }
                                if stacked, let number = counts[index] {
                                    VStack(spacing: 0) {
                                        Text(titles[index])
                                        Text(number).monospacedDigit()
                                    }.font(.system(size: 12, weight: selected ? .semibold : .medium))
                                } else {
                                    Text(labels[index])
                                }
                            }
                            .font(.system(size: 14, weight: selected ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.84)
                            .padding(.horizontal, 4)
                            .foregroundStyle(Color(nsColor: selected ? accent.workspace.text : WorkspacePalette.ink))
                            .frame(width: proxy.size.width / CGFloat(max(1, values.count)), height: proxy.size.height)
                            .background { if selected { WorkspaceSelectionBackground(isTab: true) } }
                            .overlay(alignment: .leading) {
                                if index > 0, !selected, values[index - 1] != selection { WorkspaceSegmentDivider() }
                            }
                        }
                    }
                }
                .workspaceSegments().allowsHitTesting(false).accessibilityHidden(true)
            }
            .frame(height: 33)
    }
}

enum WorkspaceSegmentLayout {
    static func singleLineWidth(_ labels: [String]) -> CGFloat {
        // Measure the selected weight so changing the selection never shifts the labels.
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return (ceil(widest) + 10) * CGFloat(labels.count)
    }
}

private struct NativeSegments<Value: Hashable>: NSViewRepresentable {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let labels: [String]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.trackingMode = .selectOne
        control.segmentStyle = .rounded
        control.segmentDistribution = .fillEqually
        control.controlSize = .large
        control.font = .systemFont(ofSize: 14, weight: .medium)
        control.target = context.coordinator
        control.action = #selector(Coordinator.selectSegment(_:))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.picker = self
        control.selectedSegmentBezelColor = context.environment.workspaceAccent.workspace.tab
        if control.segmentCount != values.count { control.segmentCount = values.count }
        for (index, text) in labels.enumerated() {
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
