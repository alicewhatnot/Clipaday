import ClipCore
import Foundation

/// `@AppStorage` keys, kept in one place so views can't drift apart.
enum AppSettings {
    /// `FilmingPreference` raw value; empty until onboarding is done.
    static let filmingPreference = "filmingPreference"
    static let reminderEnabled = "reminderEnabled"
    /// `ReminderTime.minutesSinceMidnight`.
    static let reminderMinutes = "reminderMinutes"
    static let defaultReminderMinutes = ReminderTime.defaultTime.minutesSinceMidnight
}

extension FilmingPreference {
    var title: String {
        switch self {
        case .horizontal: String(localized: "Horizontal")
        case .vertical: String(localized: "Vertical")
        }
    }

    var systemImage: String {
        switch self {
        case .horizontal: "rectangle"
        case .vertical: "rectangle.portrait"
        }
    }
}

extension DayKey {
    /// Today for someone in the phone's current time zone.
    static var today: DayKey { DayKey(date: .now, timeZone: .current) }
}
