import MainFrame
import os
import UserNotifications

/// The daily reminder. It's a rolling batch of one-off notifications rather than one
/// repeating notification, so a day that already has a clip gets no reminder. The
/// batch is refreshed whenever the app comes to the front or a clip changes.
nonisolated enum NotificationService {
    /// Each reminder's identifier is this plus its day, so rescheduling the same day
    /// replaces it rather than adding a second.
    static let reminderPrefix = "reminder-"
    /// Phase 0's single repeating reminder, removed when the batch replaces it.
    private static let legacyIdentifier = "daily-reminder"

    /// Returns false if the user declines or has turned notifications off.
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }

    /// Schedules the next reminders, skipping days in `filledDays`. Never asks for
    /// permission: Settings does that when the reminder is turned on.
    static func scheduleReminders(at time: ReminderTime, dayStartsAt: Int, filledDays: Set<DayKey>) async {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }

        let plan = ReminderPlan.upcoming(
            at: time, dayStartsAt: dayStartsAt, now: .now, timeZone: .current, filledDays: filledDays
        )
        let wanted = Set(plan.map { identifier(for: $0.day) })
        let stale = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { ($0.hasPrefix(reminderPrefix) && !wanted.contains($0)) || $0 == legacyIdentifier }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        // A reminder already showing for a day that's now done is no longer needed.
        center.removeDeliveredNotifications(withIdentifiers: filledDays.map(identifier(for:)))

        for reminder in plan {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Today's clip")
            content.body = String(localized: "Take a moment to capture today.")
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fireComponents, repeats: false)
            try? await center.add(UNNotificationRequest(
                identifier: identifier(for: reminder.day), content: content, trigger: trigger
            ))
        }
        let next = plan.first?.day.string ?? "none"
        Logger(subsystem: "everyframe", category: "reminders")
            .info("Scheduled \(plan.count) reminders, next for \(next, privacy: .public); removed \(stale.count)")
    }

    static func cancelReminders() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(reminderPrefix) || $0 == legacyIdentifier }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    private static func identifier(for day: DayKey) -> String {
        reminderPrefix + day.string
    }
}
