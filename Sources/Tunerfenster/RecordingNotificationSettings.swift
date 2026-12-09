import SwiftUI
import UserNotifications

struct RecordingNotificationSettings: View {
    @ObservedObject private var notifications = RecordingNotifications.shared
    @State private var failure: AppError?
    @State private var denied = false

    var body: some View {
        Text(L10n.text("recordingNotices")).font(.headline)
        ForEach(RecordingNotice.allCases, id: \.self) { notice in
            Toggle(notice.title, isOn: Binding(get: { notifications.enabled.contains(notice) }, set: { value in
                Task {
                    do {
                        try await notifications.setEnabled(notice, to: value)
                        failure = nil
                    } catch { failure = .wrapping(error) }
                    await checkPermission()
                }
            }))
            .disabled(notifications.requestingPermission)
            .accessibilityIdentifier("recordingNotice_" + notice.rawValue)
        }
        Text(L10n.text("recordingNoticesHelp")).font(.caption).foregroundStyle(.secondary)
            .task { await checkPermission() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await checkPermission() }
            }
        if denied || failure != nil {
            Text(denied ? L10n.text("recordingNoticeDenied") : failure?.localizedDescription ?? "")
                .font(.caption).foregroundStyle(ThemeColors.warning)
            if denied, let url = SystemProgrammeNotifications.settingsURL {
                Link(L10n.text("reminderOpenNotificationSettings"), destination: url).font(.caption)
            }
        }
    }

    private func checkPermission() async {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status == .authorized || status == .provisional {
            if case .message("recordingNoticeDenied", _) = failure { failure = nil }
        }
        if case .message("recordingNoticeDenied", _) = failure { denied = true }
        else { denied = status == .denied }
    }
}
