import Foundation

/// The features of the one-off unlock (Plus). Everything else is free, including
/// exporting original media and every video, which never has a watermark.
///
/// Export features can be tried freely and previewed; only exporting with them asks for
/// the unlock. Settings that can't be previewed (the reminder, the day start, the import
/// time) ask when they're changed.
public enum PlusFeature: String, CaseIterable, Sendable {
    /// Auto Import's Custom period.
    case importCustomRange
    /// Choosing the time an import prefers when a day has several photos (Closest To).
    case importPreferredTime
    /// Day Starts At, other than midnight.
    case dayStart
    case dailyReminder
    /// Exporting a week, a month or a custom range. A year is free.
    case exportPeriod
    case dateOnClips
    /// A tempo for the user's own song, so clips change in time with it. Built-in songs
    /// keep theirs for free.
    case ownSongTempo
    /// A photo or clip of the user's choice behind the Opening or Ending.
    case bookendMedia
    /// The Opening's text changed from what it's given, or any text on the Ending.
    case bookendText
}

public enum PlusPolicy {
    /// The Plus features an export with these settings uses, in a fixed order.
    public static func exportFeatures(
        period: ExportRange.Kind,
        range: ExportRange,
        showsDate: Bool,
        music: MusicSettings,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> [PlusFeature] {
        var features: [PlusFeature] = []
        if period != .year { features.append(.exportPeriod) }
        if showsDate { features.append(.dateOnClips) }
        if let song = music.song, !song.isBuiltIn, music.bpm != nil { features.append(.ownSongTempo) }
        let bookends = [music.opening, music.ending].filter(\.isOn)
        if bookends.contains(where: { $0.background == .custom && $0.media != nil }) { features.append(.bookendMedia) }
        if usesOwnText(music.opening, period: period, range: range, locale: locale, timeZone: timeZone)
            || (music.ending.isOn && music.ending.shownText != nil) {
            features.append(.bookendText)
        }
        return features
    }

    /// The Plus features an import with these settings uses.
    public static func importFeatures(period: ExportRange.Kind?) -> [PlusFeature] {
        period == .custom ? [.importCustomRange] : []
    }

    /// Whether the Opening shows text other than what it's given for the period.
    private static func usesOwnText(_ opening: Bookend, period: ExportRange.Kind, range: ExportRange, locale: Locale, timeZone: TimeZone) -> Bool {
        guard opening.isOn, let shown = opening.shownText else { return false }
        let given = Bookend.openingDefaults(for: period, range: range, locale: locale, timeZone: timeZone).text
        return shown.trimmingCharacters(in: .whitespacesAndNewlines) != given.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
