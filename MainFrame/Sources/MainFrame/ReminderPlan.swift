import Foundation

/// Which reminders to schedule so a day that already has a clip gets none.
///
/// A repeating notification can't skip a day, so the app schedules a rolling batch of
/// one-off reminders instead and refreshes it whenever it opens or a clip changes. iOS
/// keeps at most 64 pending notifications per app, so the batch stays under that.
public enum ReminderPlan {
    /// Comfortably under iOS's limit of 64 pending notifications.
    public static let maximumCount = 60

    public struct Reminder: Hashable, Sendable {
        /// The day the reminder is for, which is the day a clip taken then is saved to.
        public let day: DayKey
        /// The calendar date and time it fires, in the phone's local time. Deliberately
        /// without a time zone, so it follows the phone when travelling.
        public let fireComponents: DateComponents
    }

    /// The next reminders after `now`, skipping days in `filledDays`.
    ///
    /// A reminder belongs to the day a clip taken at that moment would go on, so with
    /// days starting at 4am, a 1am reminder is for the night before.
    public static func upcoming(
        at time: ReminderTime,
        dayStartsAt: Int,
        now: Date,
        timeZone: TimeZone,
        filledDays: Set<DayKey>,
        count: Int = maximumCount
    ) -> [Reminder] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfToday = calendar.startOfDay(for: now)
        var reminders: [Reminder] = []
        // A filled day is skipped, so look further ahead than `count` days. A year of
        // filled days just means nothing is scheduled until the app next opens.
        for offset in 0..<(count + 366) where reminders.count < count {
            guard let date = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                  let fire = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: date),
                  fire > now
            else { continue }
            let day = DayKey(date: fire, timeZone: timeZone, dayStartsAt: dayStartsAt)
            guard !filledDays.contains(day) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            reminders.append(Reminder(day: day, fireComponents: parts))
        }
        return reminders
    }
}
