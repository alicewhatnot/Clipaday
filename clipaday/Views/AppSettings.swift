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
    /// Minutes after midnight when a new day begins; clips before it count as the day before.
    nonisolated static let dayStartMinutes = "dayStartMinutes"
    /// Whether toolbar buttons show their names next to their icons. On by default.
    static let showButtonLabels = "showButtonLabels"
    /// Midnight to 6am: late enough for a night out, early enough to stay the night before.
    static let dayStartChoices = Array(stride(from: 0, through: 6 * 60, by: 60))

    /// The stored day start, readable from services. 0 (midnight) when never set.
    nonisolated static var dayStart: Int {
        UserDefaults.standard.integer(forKey: dayStartMinutes)
    }

    /// `MediaPriority.storageString`: which kind Import prefers when a day has several.
    static let importPriority = "importPriority"
    /// How many quarter turns clockwise the calendar's recap preview is shown at, 0 to 3.
    static let recapQuarterTurns = "recapQuarterTurns"
    /// `LibrarySource.storageString`: the album Auto Import last used, or empty for all photos.
    static let importSource = "importSource"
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
    /// Today for someone in the phone's current time zone, using the day start from Settings.
    static var today: DayKey { DayKey(date: .now, timeZone: .current, dayStartsAt: AppSettings.dayStart) }
}
