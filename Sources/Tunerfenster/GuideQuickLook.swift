import SwiftUI

struct GuideQuickLook: View {
    let event: Programme
    let channelName: String
    let clockFormat: ClockFormat
    let api: API?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(channelName).font(.headline).lineLimit(1)
                if event.isCurrent(at: Date()) { LiveIndicator() }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(L10n.text("close"))
                    .keyboardShortcut(.space, modifiers: [])
            }.padding(.horizontal, 20).padding(.vertical, 14)
                .background(WorkspacePalette.chrome)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ProgrammeSummary(event: event, clockFormat: clockFormat, showsDate: true)
                    ProgrammeArtwork(api: api, references: event.imageReferences, detail: event.details)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .frame(maxHeight: 395)
        }
        .frame(width: 550)
        .background(Color(nsColor: WorkspacePalette.canvas))
        .onExitCommand { dismiss() }
        .accessibilityIdentifier("guideQuickLook")
    }
}
