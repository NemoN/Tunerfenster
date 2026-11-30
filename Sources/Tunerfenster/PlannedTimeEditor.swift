import SwiftUI

struct PlannedTimeEditor: View {
    let savedStart: Date
    let savedEnd: Date
    let busy: Bool
    let save: (Date, Date) -> Void
    let cancelRecording: () -> Void
    @State private var editedStart: Date?
    @State private var editedEnd: Date?

    var body: some View {
        let start = editedStart ?? savedStart, end = editedEnd ?? savedEnd
        let changed = start != savedStart || end != savedEnd
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                dateRow("plannedStart", date: Binding(get: { start }, set: { editedStart = $0 }))
                dateRow("plannedEnd", date: Binding(get: { end }, set: { editedEnd = $0 }))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions(start: start, end: end, changed: changed) }
                VStack(alignment: .leading, spacing: 8) { actions(start: start, end: end, changed: changed) }
            }
        }.disabled(busy)
        .onChange(of: savedStart) { _, value in if value == editedStart { editedStart = nil } }
        .onChange(of: savedEnd) { _, value in if value == editedEnd { editedEnd = nil } }
    }

    private func dateRow(_ key: String, date: Binding<Date>) -> some View {
        GridRow {
            Text(L10n.text(key)).font(.callout)
            DatePicker(L10n.text(key), selection: date).labelsHidden().datePickerStyle(.field)
        }
    }

    @ViewBuilder private func actions(start: Date, end: Date, changed: Bool) -> some View {
        Button(L10n.text("connect")) { save(start, end) }.buttonStyle(WorkspaceButtonStyle(prominent: true))
            .disabled(!changed || start <= Date() || end <= start)
        Button(L10n.text("cancelPlannedAction"), action: cancelRecording)
            .buttonStyle(WorkspaceButtonStyle())
    }
}
