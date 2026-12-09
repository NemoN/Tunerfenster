import SwiftUI
import UserNotifications

struct ProgrammeReminder: Codable, Equatable, Identifiable {
    let serverID: String
    let channelID: String
    let eventID: Int
    let title: String
    let channel: String
    let start: Date
    let stop: Date
    var id: String { "programme:\(serverID)/\(channelID)/\(eventID)" }

    init(serverID: String, event: Programme, channel: String) {
        self.serverID = serverID
        channelID = event.channelUuid
        eventID = event.id
        title = event.title ?? channel
        self.channel = channel
        start = event.startDate
        stop = event.stopDate
    }

    func delay(from now: Date) -> TimeInterval { max(1, start.timeIntervalSince(now) - 300) }
}

@MainActor
protocol ProgrammeNotificationScheduling {
    func authorize() async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func remove(_ id: String)
}

struct SystemProgrammeNotifications: ProgrammeNotificationScheduling {
    static let settingsURL: URL? = {
        var components = URLComponents(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        if let identifier = Bundle.main.bundleIdentifier {
            components?.queryItems = [URLQueryItem(name: "id", value: identifier)]
        }
        return components?.url
    }()

    func authorize() async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .denied: return false
        case .authorized, .provisional: return true
        case .notDetermined: return try await center.requestAuthorization(options: [.alert, .sound])
        @unknown default: return try await center.requestAuthorization(options: [.alert, .sound])
        }
    }
    func add(_ request: UNNotificationRequest) async throws { try await UNUserNotificationCenter.current().add(request) }
    func remove(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
}

@MainActor
final class ProgrammeReminders: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = ProgrammeReminders()
    private static let storeKey = "programmeRemindersV1"
    private static let category = "programmeReminder"
    private static let watch = "watchProgramme"
    private let notifications: any ProgrammeNotificationScheduling
    private let defaults: UserDefaults
    @Published private(set) var saved: [String: ProgrammeReminder]
    @Published private(set) var busy = Set<String>()
    @Published var watchRequest: ProgrammeReminder?

    init(defaults: UserDefaults = .standard, notifications: (any ProgrammeNotificationScheduling)? = nil) {
        self.notifications = notifications ?? SystemProgrammeNotifications()
        self.defaults = defaults
        saved = defaults.data(forKey: Self.storeKey).flatMap {
            try? JSONDecoder().decode([String: ProgrammeReminder].self, from: $0)
        }?.filter { $0.value.stop > Date() } ?? [:]
        super.init()
    }

    func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let action = UNNotificationAction(identifier: Self.watch, title: L10n.text("reminderWatch"), options: .foreground)
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [action], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: RecordingNotifications.category, actions: [], intentIdentifiers: [], options: [])
        ])
    }

    func toggle(_ reminder: ProgrammeReminder) async throws {
        guard busy.insert(reminder.id).inserted else { return }
        defer { busy.remove(reminder.id) }
        if saved[reminder.id] != nil {
            remove(reminder.id)
            return
        }
        do {
            guard try await notifications.authorize() else { throw AppError.message("reminderDenied") }
            guard busy.contains(reminder.id) else { return }
            guard reminder.start > Date() else { throw AppError.message("reminderAlreadyStarted") }
            try await schedule(reminder)
        } catch let error as UNError where error.code == .notificationsNotAllowed {
            throw AppError.message("reminderDenied")
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.storeKey) }
    }

    func remove(_ id: String) {
        notifications.remove(id)
        saved.removeValue(forKey: id)
        persist()
    }

    func removeServer(_ serverID: String) {
        let ids = Set(saved.values.filter { $0.serverID == serverID }.map(\.id))
            .union(busy.filter { $0.hasPrefix("programme:\(serverID)/") })
        for id in ids { busy.remove(id); remove(id) }
    }

    private func schedule(_ reminder: ProgrammeReminder) async throws {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = "\(reminder.channel) · \(L10n.time(reminder.start, seconds: false))"
        content.categoryIdentifier = Self.category
        content.sound = .default
        content.userInfo = ["programme": try JSONEncoder().encode(reminder)]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: reminder.delay(from: Date()), repeats: false)
        try await notifications.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        guard busy.contains(reminder.id) else { notifications.remove(reminder.id); return }
        saved[reminder.id] = reminder
        persist()
    }

    func refresh(serverID: String, api: API) async {
        for old in Array(saved.values) where old.serverID == serverID {
            guard !Task.isCancelled else { return }
            if old.stop < Date() { remove(old.id); continue }
            do {
                let event = try await api.guideEvent(id: old.eventID, language: LanguageStore.shared.language)
                guard saved[old.id] == old, !busy.contains(old.id), !Task.isCancelled else { continue }
                if let event, event.channelUuid == old.channelID {
                    await update(event: event, serverID: serverID)
                } else {
                    remove(old.id)
                }
            } catch { continue }
        }
    }

    func update(event: Programme, serverID: String) async {
        let updated = ProgrammeReminder(serverID: serverID, event: event, channel: event.channelName ?? "")
        guard let old = saved[updated.id], old.start != updated.start || old.stop != updated.stop || old.title != updated.title,
              busy.insert(old.id).inserted else { return }
        defer { busy.remove(old.id) }
        let reminder = ProgrammeReminder(serverID: serverID, event: event, channel: event.channelName ?? old.channel)
        if old.start == reminder.start && reminder.delay(from: Date()) <= 1 {
            saved[old.id] = reminder
            persist()
        } else if reminder.start > Date() {
            try? await schedule(reminder)
        } else {
            remove(old.id)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           content.categoryIdentifier == RecordingNotifications.category,
           let data = content.userInfo["recording"] as? Data {
            await RecordingNotifications.shared.open(data)
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier || response.actionIdentifier == "watchProgramme",
              let data = response.notification.request.content.userInfo["programme"] as? Data,
              let reminder = try? JSONDecoder().decode(ProgrammeReminder.self, from: data) else { return }
        await MainActor.run { watchRequest = reminder }
    }
}

struct ProgrammeReminderButton: View {
    let reminder: ProgrammeReminder
    @ObservedObject private var reminders = ProgrammeReminders.shared
    @State private var failure: AppError?

    var body: some View {
        let selected = reminders.saved[reminder.id] != nil
        Button {
            Task {
                do { try await reminders.toggle(reminder); failure = nil }
                catch { failure = .wrapping(error) }
            }
        } label: {
            Label(L10n.text(selected ? "reminderRemove" : "reminderAdd"), systemImage: selected ? "bell.slash" : "bell")
        }
        .buttonStyle(WorkspaceButtonStyle())
        .disabled(reminders.busy.contains(reminder.id))
        .help(L10n.text("reminderTiming"))
        if let failure {
            Text(failure.localizedDescription).font(.caption).foregroundStyle(ThemeColors.warning)
            if case .message("reminderDenied", _) = failure, let settingsURL = SystemProgrammeNotifications.settingsURL {
                Link(L10n.text("reminderOpenNotificationSettings"), destination: settingsURL).font(.caption)
            }
        }
    }
}
