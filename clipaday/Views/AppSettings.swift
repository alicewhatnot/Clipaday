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
    /// `MediaPriority.storageString`: which kind Import prefers when a day has several.
    static let importPriority = "importPriority"
    /// Minutes since midnight; Import prefers the clip taken closest to this time.
    static let importPreferredMinutes = "importPreferredMinutes"
}

extension MediaKind {
    var pluralTitle: String {
        switch self {
        case .livePhoto: String(localized: "Live Photos")
        case .video: String(localized: "Videos")
        case .photo: String(localized: "Photos")
        }
    }

    var systemImage: String {
        switch self {
        case .livePhoto: "livephoto"
        case .video: "video"
        case .photo: "photo"
        }
    }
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
