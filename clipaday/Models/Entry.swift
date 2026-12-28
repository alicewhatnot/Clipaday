import ClipCore
import Foundation
import SwiftData

/// One day's clip. Only metadata lives here; the media files are in Application Support.
///
/// CloudKit-ready: every property has a default, and nothing is marked unique.
/// One entry per day is enforced by `EntryStore` instead.
@Model
final class Entry {
    /// The calendar day as `yyyy-MM-dd`, fixed when the entry is made. Never recompute it
    /// from `capturedAt`, because travelling would move it.
    var day: String = ""
    var capturedAt: Date = Date.distantPast
    /// The time zone `day` was worked out in, kept for reference.
    var timeZoneIdentifier: String = ""
    /// Raw values of `MediaKind` and `Origin`, stored as strings so CloudKit
    /// and predicates handle them simply.
    var kindRaw: String = MediaKind.photo.rawValue
    var originRaw: String = Origin.inApp.rawValue
    var exportedAt: Date?
    /// Relative path of the still (photo, Live Photo) or the movie (video).
    var mediaPath: String = ""
    /// Relative path of a Live Photo's paired movie.
    var pairedVideoPath: String?
    /// Size as displayed, after rotation metadata. Orientation is derived from these.
    var displayWidth: Int = 0
    var displayHeight: Int = 0
    /// Quarter turns clockwise (0–3) the user chose to show the clip at. Applied when
    /// showing and exporting; the files themselves are never rotated.
    var quarterTurns: Int = 0

    init(
        day: DayKey,
        capturedAt: Date,
        timeZone: TimeZone,
        kind: MediaKind,
        origin: Origin,
        media: StoredMedia,
        displaySize: DisplaySize
    ) {
        self.day = day.string
        self.capturedAt = capturedAt
        self.timeZoneIdentifier = timeZone.identifier
        self.kindRaw = kind.rawValue
        self.originRaw = origin.rawValue
        self.mediaPath = media.mediaPath
        self.pairedVideoPath = media.pairedVideoPath
        self.displayWidth = displaySize.width
        self.displayHeight = displaySize.height
    }

    var dayKey: DayKey? { DayKey(day) }
    var kind: MediaKind { MediaKind(rawValue: kindRaw) ?? .photo }
    var origin: Origin { Origin(rawValue: originRaw) ?? .inApp }
    var displaySize: DisplaySize { DisplaySize(width: displayWidth, height: displayHeight) }
    /// The size as the user sees it, after their own rotation.
    var shownSize: DisplaySize { displaySize.rotated(byQuarterTurns: quarterTurns) }
    var orientation: Orientation { shownSize.orientation }
    var storedMedia: StoredMedia { StoredMedia(mediaPath: mediaPath, pairedVideoPath: pairedVideoPath) }

    /// The app's copy is the only one: taken in-app and never saved to Photos.
    var isOnlyCopy: Bool { origin == .inApp && exportedAt == nil }
}
