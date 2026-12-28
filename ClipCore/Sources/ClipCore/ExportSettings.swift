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

    public static func make(_ kind: Kind, containing day: DayKey, customEnd: DayKey, firstWeekday: Int) -> ExportRange {
        switch kind {
        case .week: .week(containing: day, firstWeekday: firstWeekday)
        case .month: .month(containing: day)
        case .year: .year(containing: day)
        case .custom: ExportRange(from: day, to: customEnd)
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
    public static let clipLengthStep = 0.1
    public static let framesPerSecond = 30

    /// Always a whole number of steps within `clipLengthRange`.
    public var clipLength: Double {
        didSet { clipLength = Self.normalisedClipLength(clipLength) }
    }
    public var ratio: ExportRatio
    public var framing: Framing
    /// Where the date sits, if there is one. The text itself comes with each clip.
    public var timestampPosition: TimestampSettings.Position = .bottomLeft

    public init(clipLength: Double = 1, ratio: ExportRatio, framing: Framing = .fill) {
        self.clipLength = Self.normalisedClipLength(clipLength)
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

    /// Identifies a rendered segment. It changes whenever the clip (its file path changes on
    /// replace), its kind, the user's rotation, the clip length, the ratio or the framing
    /// changes, so a stale segment is never reused. Bump the version when the renderer's
    /// output changes.
    /// `caption` is the date text drawn on the segment, so changing what it says or where
    /// it sits re-renders the segment.
    public func segmentCacheKey(mediaPath: String, kind: MediaKind, quarterTurns: Int = 0, caption: [String] = []) -> String {
        let turns = ((quarterTurns % 4) + 4) % 4
        let captionPart = caption.isEmpty ? "-" : "\(timestampPosition.rawValue):" + caption.joined(separator: "/")
        return "v3|\(mediaPath)|\(kind.rawValue)|\(turns)|\(clipLength)|\(ratio.rawValue)|\(framing.rawValue)|\(Self.framesPerSecond)|\(captionPart)"
    }
}

/// Which part of each clip is used, and how long the result runs.
public enum ExportTiming {
    /// The stretch of a source clip to use: the middle `clipLength` seconds, which for a
    /// Live Photo is around its still. A clip shorter than `clipLength` is used whole, and
    /// its segment holds the last frame for the rest of the time (see `freezesAtEnd`).
    public static func window(clipLength: Double, sourceDuration: Double) -> (start: Double, duration: Double) {
        guard sourceDuration > 0, clipLength > 0 else { return (0, 0) }
        let duration = min(clipLength, sourceDuration)
        return ((sourceDuration - duration) / 2, duration)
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
