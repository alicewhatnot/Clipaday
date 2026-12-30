import MainFrame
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
    /// Whether the clip's file has a sound track. Nil until checked: entries made before
    /// sound was added are filled in by `AudioScanner`. Photos never have one.
    var hasAudio: Bool?
    /// The clip's own sound, set on its day page. Applied when playing and exporting;
    /// the file's audio is never changed. See `soundLevel`.
    var isSoundMuted: Bool = false
    var soundVolume: Double = 1
    /// Where in a video or Live Photo's movie its stretch starts, in seconds, chosen on its
    /// day page. Nil uses the middle (`ExportTiming.window`). Reset when the clip is replaced.
    var momentStart: Double?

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

    /// The file that holds the clip's sound, if it can have any: a video, or a Live
    /// Photo's paired movie.
    var soundPath: String? {
        switch kind {
        case .photo: nil
        case .livePhoto: pairedVideoPath
        case .video: mediaPath
        }
    }

    var soundLevel: SoundLevel {
        get { SoundLevel(isMuted: isSoundMuted, volume: soundVolume) }
        set {
            isSoundMuted = newValue.isMuted
            soundVolume = newValue.volume
        }
    }

    /// The app's copy is the only one: taken in-app and never saved to Photos.
    var isOnlyCopy: Bool { origin == .inApp && exportedAt == nil }
}

extension Entry {
    /// Two devices can each add a clip for the same day before they've synced, leaving two
    /// entries for one day (CloudKit can't enforce uniqueness). Until the user keeps one,
    /// the earliest captured is the one shown and exported, so every screen agrees.
    static func isPreferred(_ a: Entry, over b: Entry) -> Bool {
        (a.capturedAt, a.mediaPath) < (b.capturedAt, b.mediaPath)
    }

    /// The order to fetch a day's entries in, so the preferred one comes first.
    static let preferredOrder = [SortDescriptor(\Entry.capturedAt), SortDescriptor(\Entry.mediaPath)]
}

extension Sequence where Element == Entry {
    /// The preferred entry for each day; see `Entry.isPreferred(_:over:)`.
    func onePerDay() -> [DayKey: Entry] {
        var result: [DayKey: Entry] = [:]
        for entry in self {
            guard let day = entry.dayKey else { continue }
            if let current = result[day], !Entry.isPreferred(entry, over: current) { continue }
            result[day] = entry
        }
        return result
    }
}
