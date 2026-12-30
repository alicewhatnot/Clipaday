import Foundation

/// The two screens that can sit around the daily clips: the Opening before Days, and the
/// Ending after them.
public enum BookendSide: String, Hashable, Codable, Sendable, CaseIterable {
    case opening
    case ending
}

/// How long the Opening fades in from black, or the Ending fades out to black.
public enum FadeOption: Hashable, Codable, Sendable {
    case none
    case seconds(Double)
    case beats(Int)
    /// The whole Opening or Ending.
    case fullLength

    public static let secondChoices: [Double] = [0.5, 1, 2, 3]
    public static let beatChoices: [Int] = [1, 2, 4, 8]

    /// Every choice for the tempo: beats with one, seconds without.
    public static func choices(bpm: Double?) -> [FadeOption] {
        let middle: [FadeOption] = bpm == nil ? secondChoices.map { .seconds($0) } : beatChoices.map { .beats($0) }
        return [.none] + middle + [.fullLength]
    }

    /// The choices that fit in a segment `segment` seconds long: longer ones are hidden.
    public static func available(bpm: Double?, segment: Double) -> [FadeOption] {
        choices(bpm: bpm).filter { option in
            switch option {
            case .none, .fullLength: true
            default: option.length(bpm: bpm, segment: segment) <= segment + 0.0005
            }
        }
    }

    /// The chosen length in seconds, before it's limited to the segment.
    public func length(bpm: Double?, segment: Double) -> Double {
        switch self {
        case .none: 0
        case .seconds(let seconds): seconds
        // Without a tempo (only briefly, before conversion) a beat counts as half a second.
        case .beats(let beats): Double(beats) * (bpm.map { Tempo.beatLength(bpm: $0) } ?? 0.5)
        case .fullLength: segment
        }
    }

    /// The fade that's applied: never longer than the segment, so a segment shorter than
    /// the choice fades for its full length, and the choice comes back if there's room again.
    public func duration(bpm: Double?, segment: Double) -> Double {
        min(max(0, length(bpm: bpm, segment: segment)), max(0, segment))
    }

    /// The nearest choice once the tempo changes: beats with a tempo, seconds without.
    /// A beat count stays as it is when only the tempo's value changes.
    public func converted(from oldBPM: Double?, to newBPM: Double?) -> FadeOption {
        switch self {
        case .none, .fullLength:
            return self
        case .beats where oldBPM != nil && newBPM != nil:
            return self
        case .seconds where newBPM == nil:
            return self
        default:
            let seconds = length(bpm: oldBPM, segment: .infinity)
            if let newBPM {
                let beat = Tempo.beatLength(bpm: newBPM)
                let nearest = Self.beatChoices.min { abs(Double($0) * beat - seconds) < abs(Double($1) * beat - seconds) } ?? 1
                return .beats(nearest)
            }
            let nearest = Self.secondChoices.min { abs($0 - seconds) < abs($1 - seconds) } ?? 1
            return .seconds(nearest)
        }
    }
}

/// What fills an Opening or Ending.
public enum BookendBackground: String, Hashable, Codable, Sendable, CaseIterable {
    /// The first visible frame of the first clip (Opening) or the last of the last (Ending).
    case freezeFrame
    case black
    /// A photo or clip the user chose.
    case custom
}

/// A photo or clip chosen for an Opening or Ending, from a saved day or the photo library.
public struct BookendMedia: Hashable, Codable, Sendable {
    public enum Source: String, Hashable, Codable, Sendable {
        /// One of the user's days: `mediaPath` is relative to the media store.
        case day
        /// Copied from the photo library into the app: relative to its bookend folder.
        case library
    }

    public var source: Source
    public var mediaPath: String
    public var pairedVideoPath: String?
    public var kind: MediaKind
    public var quarterTurns: Int
    /// Its own sound level, also scaled by the export's clip sound.
    public var sound: SoundLevel
    public var hasAudio: Bool

    public init(source: Source, mediaPath: String, pairedVideoPath: String? = nil, kind: MediaKind, quarterTurns: Int = 0, sound: SoundLevel = .full, hasAudio: Bool = false) {
        self.source = source
        self.mediaPath = mediaPath
        self.pairedVideoPath = pairedVideoPath
        self.kind = kind
        self.quarterTurns = quarterTurns
        self.sound = sound
        self.hasAudio = hasAudio
    }

    /// Whether it moves: a video or a Live Photo's paired movie.
    public var isMoving: Bool { kind != .photo }
}

/// The settings for an Opening or Ending. Its length comes from the timeline: the Opening
/// fills the time before Days, the Ending the time after them (see `TrackLayout`).
public struct Bookend: Hashable, Codable, Sendable {
    public var isOn = false
    public var background: BookendBackground = .freezeFrame
    /// The chosen photo or clip. Kept when switching away from Custom, so switching back
    /// restores it.
    public var media: BookendMedia?
    public var showsText = false
    public var text = ""
    /// Set once the user types, so period defaults never overwrite their words.
    public var isTextEdited = false
    /// Set once the user turns the text on or off themselves.
    public var isShowsTextEdited = false
    public var fade: FadeOption
    /// Fades the song with the picture, when there is one and a fade is chosen.
    public var fadesMusic: Bool
    /// The text's typeface.
    public var font: TextFont = .system

    public init(side: BookendSide) {
        switch side {
        case .opening:
            fade = .none
            fadesMusic = false
        case .ending:
            fade = .fullLength
            fadesMusic = true
        }
    }

    enum CodingKeys: String, CodingKey {
        case isOn, background, media, showsText, text, isTextEdited, isShowsTextEdited, fade, fadesMusic, font
    }

    /// Saved by an earlier version, it lacks newer keys; those take their defaults rather
    /// than losing the whole draft.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try container.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
        background = try container.decodeIfPresent(BookendBackground.self, forKey: .background) ?? .freezeFrame
        media = try container.decodeIfPresent(BookendMedia.self, forKey: .media)
        showsText = try container.decodeIfPresent(Bool.self, forKey: .showsText) ?? false
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        isTextEdited = try container.decodeIfPresent(Bool.self, forKey: .isTextEdited) ?? false
        isShowsTextEdited = try container.decodeIfPresent(Bool.self, forKey: .isShowsTextEdited) ?? false
        fade = try container.decodeIfPresent(FadeOption.self, forKey: .fade) ?? .none
        fadesMusic = try container.decodeIfPresent(Bool.self, forKey: .fadesMusic) ?? false
        font = try container.decodeIfPresent(TextFont.self, forKey: .font) ?? .system
    }

    /// The custom media, if that's the background in use.
    public var customMedia: BookendMedia? { background == .custom ? media : nil }

    /// The text that's drawn: nothing when it's off or empty.
    public var shownText: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return showsText && !trimmed.isEmpty ? text : nil
    }

    /// The Opening's text for a period, until the user changes it: on with the month for
    /// a month export, the year for a year export; off for anything else, ready with the
    /// date range if turned on.
    public mutating func applyOpeningDefaults(for kind: ExportRange.Kind, range: ExportRange, locale: Locale = .current, timeZone: TimeZone = .current) {
        let defaults = Self.openingDefaults(for: kind, range: range, locale: locale, timeZone: timeZone)
        if !isShowsTextEdited { showsText = defaults.showsText }
        if !isTextEdited { text = defaults.text }
    }

    public static func openingDefaults(for kind: ExportRange.Kind, range: ExportRange, locale: Locale = .current, timeZone: TimeZone = .current) -> (showsText: Bool, text: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        let start = range.start.startDate(in: timeZone)
        let end = range.end.startDate(in: timeZone)
        func format(_ template: String) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: start)
        }
        switch kind {
        case .month:
            return (true, format("MMMMy"))
        case .year:
            return (true, format("y"))
        case .week, .custom:
            let formatter = DateIntervalFormatter()
            formatter.calendar = calendar
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateTemplate = "dMMMMy"
            // Text is on for every period once the Opening is turned on.
            return (true, formatter.string(from: start, to: end))
        }
    }
}
