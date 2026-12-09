import SwiftUI

/// Snapshot the selected programme and its connection before the next EPG or live update.
struct GuideAutoTimerRequest: Identifiable {
    let id = UUID()
    let selection: GuideSelectedProgramme
    let api: API
    let timeZone: TimeZone
    let cachedOptions: AutoTimerChannelOptions?
    var rule: AutoRecordingRule?
}

struct GuideAutoTimerSheet: View {
    let request: GuideAutoTimerRequest
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var loadedOptions: AutoTimerChannelOptions?
    @State private var error: AppError?
    @State private var reload = UUID()
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text(request.rule == nil ? "guideCreateAutoTimer" : "guideEditAutoTimer")).font(.system(size: 18, weight: .bold))
            Divider()
            if let error {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(ThemeColors.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let options = request.cachedOptions ?? loadedOptions {
                AutoTimerEditor(rule: request.rule, options: options, api: request.api, previewBesideFields: true,
                                scrollsFields: true, serverID: request.selection.serverID, busy: saving, timeZone: request.timeZone,
                                initialEdits: request.rule == nil ? .init(title: request.selection.event.title, channel: request.selection.event.channelUuid) : .init(),
                                save: save, cancel: { dismiss() })
                    .frame(height: 470)
            } else {
                if error == nil { ProgressView().controlSize(.small) }
                HStack {
                    if error != nil { Button(L10n.text("retryRecordings")) { reload = UUID() } }
                    Button(L10n.text("cancel")) { dismiss() }
                }.buttonStyle(WorkspaceButtonStyle())
            }
        }
        .padding(20).frame(width: 650, alignment: .leading)
        .background(Color(nsColor: WorkspacePalette.panel))
        .interactiveDismissDisabled(saving)
        .task(id: reload) {
            guard request.cachedOptions == nil else { return }
            error = nil
            do { loadedOptions = try await AutoTimerChannelOptions.load(from: request.api) }
            catch { if !Task.isCancelled { self.error = .wrapping(error) } }
        }
    }

    private func save(_ edits: AutoRecordingRuleEdits) async {
        saving = true
        defer { saving = false }
        error = nil
        do {
            if let rule = request.rule {
                try await request.api.saveAutoRecordingRule(id: rule.id, edits: edits)
            } else {
                try await request.api.createAutoRecordingRule(edits)
            }
            didSave()
        } catch { self.error = .wrapping(error) }
    }
}
