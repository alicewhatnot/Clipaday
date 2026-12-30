import Foundation

/// The shape of an exported video.
public enum ExportRatio: String, CaseIterable, Codable, Sendable {
    case wide16x9 = "16:9"
    case standard4x3 = "4:3"
    case classic3x2 = "3:2"
    case square = "1:1"
    case tall9x16 = "9:16"
    case standard3x4 = "3:4"
    case classic2x3 = "2:3"

    public var widthUnits: Int { units.width }
    public var heightUnits: Int { units.height }

    public var orientation: Orientation {
        Orientation(width: widthUnits, height: heightUnits)
    }

    /// Shapes that suit the preference, in display order. Square suits both.
    public static func recommended(for preference: FilmingPreference) -> [ExportRatio] {
        switch preference {
        case .horizontal: [.wide16x9, .standard4x3, .classic3x2, .square]
        case .vertical: [.tall9x16, .standard3x4, .classic2x3, .square]
        }
    }

    /// The rest, shown under "Other shapes".
    public static func others(for preference: FilmingPreference) -> [ExportRatio] {
        let recommended = recommended(for: preference)
        return allCases.filter { !recommended.contains($0) }
    }

    public static func defaultRatio(for preference: FilmingPreference) -> ExportRatio {
        preference == .horizontal ? .standard4x3 : .standard3x4
    }

    /// Output size in pixels: the short side is 1080, both sides even for the encoder.
    public var renderSize: (width: Int, height: Int) {
        let shortSide = 1080
        let short = min(widthUnits, heightUnits)
        let long = max(widthUnits, heightUnits)
        let longSide = Int((Double(shortSide) * Double(long) / Double(short)).rounded()) / 2 * 2
        return widthUnits >= heightUnits ? (longSide, shortSide) : (shortSide, longSide)
    }

    private var units: (width: Int, height: Int) {
        let parts = rawValue.split(separator: ":").compactMap { Int($0) }
        return (parts[0], parts[1])
    }
}

/// How a clip that doesn't match the export shape is placed.
public enum Framing: String, CaseIterable, Codable, Sendable {
    /// The whole clip, over a blurred copy of itself. The default: nothing is lost.
    case fit
    /// Fills the frame, cropping what doesn't fit.
    case fill

    /// Where a clip of `source` size (as shown: after its rotation metadata and the
    /// user's rotation) sits in a `target` frame, centred and never distorted. Fit
    /// scales it to fit inside, leaving bars for the blurred background; Fill scales it
    /// to cover, the overflow cropped. Both the renderer and the preview place clips
    /// with this, so they match. Nil for an empty source.
    public func placement(source: (width: Double, height: Double), target: (width: Double, height: Double)) -> (x: Double, y: Double, width: Double, height: Double)? {
        guard source.width > 0, source.height > 0 else { return nil }
        let scale = self.scale(source: source, target: target)
        let width = source.width * scale
        let height = source.height * scale
        return ((target.width - width) / 2, (target.height - height) / 2, width, height)
    }

    /// How much a clip is scaled by: the smaller ratio for Fit, the larger for Fill.
    public func scale(source: (width: Double, height: Double), target: (width: Double, height: Double)) -> Double {
        guard source.width > 0, source.height > 0 else { return 1 }
        let ratios = (target.width / source.width, target.height / source.height)
        return self == .fit ? min(ratios.0, ratios.1) : max(ratios.0, ratios.1)
    }
}

/// The days an export covers, inclusive.
public struct ExportRange: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case week, month, year, custom
    }

    public let start: DayKey
    public let end: DayKey

    /// Swaps the ends if given backwards.
    public init(from start: DayKey, to end: DayKey) {
        self.start = min(start, end)
        self.end = max(start, end)
    }

    /// `firstWeekday` follows `Calendar`: 1 is Sunday, 2 is Monday.
    public static func week(containing day: DayKey, firstWeekday: Int) -> ExportRange {
        let back = (day.weekday - firstWeekday + 7) % 7
        let start = day.adding(days: -back)
        return ExportRange(from: start, to: start.adding(days: 6))
    }

    public static func month(containing day: DayKey) -> ExportRange {
        let days = CalendarMonth(containing: day).days
        return ExportRange(from: days.first!, to: days.last!)
    }

    public static func year(containing day: DayKey) -> ExportRange {
        ExportRange(from: DayKey(year: day.year, month: 1, day: 1)!, to: DayKey(year: day.year, month: 12, day: 31)!)
    }

    /// `day` and the six days after it, so a week from a Wednesday runs to the Tuesday.
    public static func week(starting day: DayKey) -> ExportRange {
        ExportRange(from: day, to: day.adding(days: 6))
    }

    /// From `day` to the day before the same date next month: 15 March to 14 April.
    public static func month(starting day: DayKey) -> ExportRange {
        ExportRange(from: day, to: dayBefore(day.day, in: CalendarMonth(containing: day).adding(months: 1)))
    }

    /// From `day` to the day before the same date next year: 15 March 2026 to 14 March 2027.
    public static func year(starting day: DayKey) -> ExportRange {
        ExportRange(from: day, to: dayBefore(day.day, in: CalendarMonth(year: day.year + 1, month: day.month)!))
    }

    /// The day before date `day` of `month`. When the month is too short to have that
    /// date (31 January to February), the range runs to the month's last day instead,
    /// so it never stops short of a month.
    private static func dayBefore(_ day: Int, in month: CalendarMonth) -> DayKey {
        DayKey(year: month.year, month: month.month, day: day)?.adding(days: -1) ?? month.days.last!
    }

    /// The range the export screen shows: starting on the chosen day, or from it to
    /// `customEnd`, never running past `today`.
    public static func make(_ kind: Kind, starting day: DayKey, customEnd: DayKey, today: DayKey) -> ExportRange {
        let range: ExportRange = switch kind {
        case .week: .week(starting: day)
        case .month: .month(starting: day)
        case .year: .year(starting: day)
        case .custom: ExportRange(from: day, to: customEnd)
        }
        return ExportRange(from: range.start, to: min(range.end, max(today, range.start)))
    }

    /// Where a range starts until the user picks a day: the last full week, month or
    /// year before the current one. Nil for a custom range, which keeps its own dates.
    public static func defaultStart(for kind: Kind, today: DayKey, firstWeekday: Int) -> DayKey? {
        switch kind {
        case .week: week(containing: today, firstWeekday: firstWeekday).start.adding(days: -7)
        case .month: CalendarMonth(containing: today).adding(months: -1).firstDay
        case .year: DayKey(year: today.year - 1, month: 1, day: 1)
        case .custom: nil
        }
    }

    public func contains(_ day: DayKey) -> Bool { start <= day && day <= end }

    public var days: [DayKey] {
        var result: [DayKey] = []
        var day = start
        while day <= end {
            result.append(day)
            day = day.adding(days: 1)
        }
        return result
    }
}

/// Everything about an export except which days it covers.
public struct ExportSettings: Hashable, Codable, Sendable {
    /// The lengths a clip can be, in steps of `clipLengthStep`.
    public static let clipLengthRange: ClosedRange<Double> = 0.1...3
    public static let defaultClipLength = 1.0
    public static let clipLengthStep = 0.1
    public static let framesPerSecond = 30

    /// The exact length of every clip, within `clipLengthRange`. Sliders snap it (to a
    /// tenth, or to whole beats with a BPM) before it gets here; this keeps the exact
    /// value, as beats rarely land on a tenth.
    public var clipLength: Double {
        didSet { clipLength = Self.tidiedClipLength(clipLength) }
    }
    public var ratio: ExportRatio
    public var framing: Framing
    /// Where the date sits, if there is one. The text itself comes with each clip.
    public var timestampPosition: TimestampSettings.Position = .bottomLeft
    /// The date's typeface.
    public var timestampFont: TextFont = .system

    public init(clipLength: Double = 1, ratio: ExportRatio, framing: Framing = .fill) {
        self.clipLength = Self.tidiedClipLength(clipLength)
        self.ratio = ratio
        self.framing = framing
    }

    /// Snaps to the nearest step and keeps within range. A slider gives values such as
    /// 0.30000000000000004, which would otherwise change the cache key and the label.
    public static func normalisedClipLength(_ length: Double) -> Double {
        let steps = (length / clipLengthStep).rounded()
        let snapped = steps * clipLengthStep
        // Rounding again to one decimal place removes the error the multiply adds back.
        let tidy = (snapped * 10).rounded() / 10
        return min(max(tidy, clipLengthRange.lowerBound), clipLengthRange.upperBound)
    }

    /// Keeps a length within range and drops float noise below a microsecond, so the same
    /// choice always gives the same value, without rounding a beat length to a tenth.
    public static func tidiedClipLength(_ length: Double) -> Double {
        guard length.isFinite else { return 1 }
        let clamped = min(max(length, clipLengthRange.lowerBound), clipLengthRange.upperBound)
        return (clamped * 1_000_000).rounded() / 1_000_000
    }

    /// Identifies a rendered segment. It changes whenever the clip (its file path changes on
    /// replace), its kind, the user's rotation, the clip length, the ratio or the framing
    /// changes, so a stale segment is never reused. Bump the version when the renderer's
    /// output changes.
    /// `caption` is the date text drawn on the segment, so changing what it says or where
    /// it sits re-renders the segment.
    /// `frameCount` is the segment's own length, which `ClipTimeline` can vary by a frame
    /// between clips; it defaults to the clip length's.
    public func segmentCacheKey(mediaPath: String, kind: MediaKind, quarterTurns: Int = 0, caption: [String] = [], frameCount: Int? = nil, chosenStart: Double? = nil) -> String {
        let turns = ((quarterTurns % 4) + 4) % 4
        // The font is only named when it isn't the system's, so segments already cached
        // with the system font stay valid.
        let fontPart = timestampFont == .system ? "" : "\(timestampFont.rawValue):"
        let captionPart = caption.isEmpty ? "-" : "\(timestampPosition.rawValue):\(fontPart)" + caption.joined(separator: "/")
        let frames = frameCount ?? ExportTiming.frameCount(duration: clipLength)
        return "v5|\(mediaPath)|\(kind.rawValue)|\(turns)|\(frames)f|\(ratio.rawValue)|\(framing.rawValue)|\(Self.framesPerSecond)|\(captionPart)"
            + ExportTiming.momentKey(chosenStart)
    }

    /// Identifies a clip's cached sound: only the clip and how many frames it fills
    /// matter, so changing the shape, framing, date or any volume never redoes it.
    /// Volumes are applied when the final video is mixed.
    public static func audioCacheKey(mediaPath: String, kind: MediaKind, frameCount: Int, chosenStart: Double? = nil) -> String {
        // a2: only the clip's enabled sound track is read.
        "a2|\(mediaPath)|\(kind.rawValue)|\(frameCount)f|\(framesPerSecond)" + ExportTiming.momentKey(chosenStart)
    }
}

/// Which part of each clip is used, and how long the result runs.
public enum ExportTiming {
    /// The stretch of a source clip to use: the middle `clipLength` seconds, which for a
    /// Live Photo is around its still. A clip shorter than `clipLength` is used whole, and
    /// its segment holds the last frame for the rest of the time (see `freezesAtEnd`).
    /// `chosenStart` is the moment the user picked on the day page; the stretch starts
    /// there, moved back only as far as needed to fit before the clip ends.
    public static func window(clipLength: Double, sourceDuration: Double, chosenStart: Double? = nil) -> (start: Double, duration: Double) {
        guard sourceDuration > 0, clipLength > 0 else { return (0, 0) }
        let duration = min(clipLength, sourceDuration)
        guard let chosenStart else { return ((sourceDuration - duration) / 2, duration) }
        return (min(max(0, chosenStart), sourceDuration - duration), duration)
    }

    /// The chosen moment as part of a cache key, to the millisecond. Empty for the middle,
    /// so segments and sounds cached before moments could be chosen stay valid.
    public static func momentKey(_ chosenStart: Double?) -> String {
        chosenStart.map { "|@\(Int(($0 * 1000).rounded()))ms" } ?? ""
    }

    /// Whether a clip is too short to fill `clipLength`, so its last frame is held at the
    /// end. Judged in whole frames, so a clip a hair short doesn't count.
    public static func freezesAtEnd(clipLength: Double, sourceDuration: Double) -> Bool {
        frameCount(duration: min(clipLength, sourceDuration)) < frameCount(duration: clipLength)
    }

    /// Frames in a segment, at least one so no clip disappears.
    public static func frameCount(duration: Double, framesPerSecond: Int = ExportSettings.framesPerSecond) -> Int {
        max(1, Int((duration * Double(framesPerSecond)).rounded()))
    }

    /// Length of the finished video, from each segment's frame count.
    public static func totalDuration(frameCounts: [Int], framesPerSecond: Int = ExportSettings.framesPerSecond) -> Double {
        Double(frameCounts.reduce(0, +)) / Double(framesPerSecond)
    }
}
