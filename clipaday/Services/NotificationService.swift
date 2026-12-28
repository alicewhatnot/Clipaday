import ClipCore
import UserNotifications

/// The daily reminder. Phase 0 uses a single repeating notification, which stays well
/// under iOS's 64-pending limit. Skipping completed days (Phase 2) needs one-offs instead.
nonisolated enum NotificationService {
    private static let identifier = "daily-reminder"

    /// Returns false if the user declines or has turned notifications off.
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }

    /// Replaces any existing reminder. Fires at the same local time each day,
    /// following the phone's time zone when travelling.
    static func scheduleDailyReminder(at time: ReminderTime) async throws {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Today's clip")
        content.body = String(localized: "Take a moment to capture today.")
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: time.hour, minute: time.minute),
            repeats: true
        )
        try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    static func cancelDailyReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}
