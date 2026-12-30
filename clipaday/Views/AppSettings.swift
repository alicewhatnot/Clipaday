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
    /// `LibrarySource.storageString`: the album Auto Import last used, or empty for all photos.
    static let importSource = "importSource"
    /// Minutes since midnight; Import prefers the clip taken closest to this time.
    static let importPreferredMinutes = "importPreferredMinutes"
    /// Whether imports pick the clip closest to that time (Plus); off picks the first taken.
    static let importUsesPreferredTime = "importUsesPreferredTime"
    /// Whether the home page shows the gallery of squares rather than the calendar.
    static let showsGallery = "showsGallery"
    /// The export's clip length in seconds, exact (a whole number of beats with a tempo).
    /// Shared by the export and music screens' sliders.
    static let exportClipLength = "exportClipLength"
    /// The export's shape (`ExportRatio` raw value), empty to follow the filming
    /// preference. Remembered for the next export, as are framing and clip sound.
    static let exportRatio = "exportRatio"
    /// `Framing` raw value.
    static let exportFraming = "exportFraming"
    /// `SoundLevel` as JSON: the level for the clips' own sound in an export. Read only
    /// when there's no saved draft, from before drafts were saved.
    static let exportClipSound = "exportClipSound"
    /// `MusicSettings` as JSON: the export being set up (song, timeline, Opening, Ending,
    /// sound levels), saved as it changes so it's all there when Export opens again,
    /// exported or not. Only Reset to Defaults clears it.
    static let exportDraft = "exportDraft"
    /// `ExportRange.Kind` raw value: the period last used.
    static let exportPeriod = "exportPeriod"
    /// True while an export is running, and after one that was stopped other than by the
    /// user (iOS ending it, the app closing, an error), so Export offers to carry on.
    static let exportUnfinished = "exportUnfinished"
    /// How many exports have finished, for the rating prompt (`ReviewPolicy`).
    static let finishedExports = "finishedExports"
    /// The app version the rating prompt was last asked in, so it's asked once per version.
    static let reviewAskedVersion = "reviewAskedVersion"
    /// Whether Plus was owned when StoreKit last said, so features are right at launch.
    static let plusUnlocked = "plusUnlocked"

    /// The export period before the user picks one: a month with Plus, and otherwise a
    /// year, which is free, so a first export never asks for Plus.
    static var defaultExportPeriod: ExportRange.Kind { PlusStore.shared.isUnlocked ? .month : .year }
    /// Date on Clips starts on with Plus and off without, for the same reason.
    static var defaultShowsTimestamp: Bool { PlusStore.shared.isUnlocked }
    /// `DayKey` strings: the period's start, and a custom period's end. Kept after
    /// exporting, like every export setting, until Reset to Defaults.
    static let exportStartDay = "exportStartDay"
    static let exportCustomEndDay = "exportCustomEndDay"
    /// The Timeline's Simple or Advanced mode. A preference, so it's kept after exporting.
    static let timelineSimple = "timelineSimple"
    /// `TextFont` raw value: the date's typeface on clips.
    static let timestampFont = "timestampFont"
    /// A font chosen for any text is used for all of them (Opening, Ending, date).
    static let fontForAllText = "fontForAllText"
    /// `AppTheme.id` of the chosen colour theme.
    static let theme = "theme"
    /// The export's date stamp: which parts show, where, and the day's style.
    static let timestampYear = "timestampYear"
    static let timestampMonth = "timestampMonth"
    static let timestampShown = "timestampShown"
    /// `TimestampSettings.Position` raw value.
    static let timestampPosition = "timestampPosition"
    /// `TimestampSettings.DateStyle` raw value.
    static let timestampStyle = "timestampStyle"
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
