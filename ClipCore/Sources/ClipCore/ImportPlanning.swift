import Foundation

/// The order media kinds are preferred in when a day has more than one photo or video.
public struct MediaPriority: Hashable, Sendable {
    /// Every kind exactly once, most preferred first.
    public let order: [MediaKind]

    public static let `default` = MediaPriority(order: [.livePhoto, .video, .photo])

    /// Duplicates are dropped and missing kinds are added at the end, so the order is
    /// always complete even if stored settings are partial or out of date.
    public init(order: [MediaKind]) {
        var complete: [MediaKind] = []
        for kind in order + MediaKind.allCases where !complete.contains(kind) {
            complete.append(kind)
        }
        self.order = complete
    }

    /// Reads the form written by `storageString`, e.g. `livePhoto,video,photo`.
    public init(storageString: String) {
        self.init(order: storageString.split(separator: ",").compactMap { MediaKind(rawValue: String($0)) })
    }

    public var storageString: String {
        order.map(\.rawValue).joined(separator: ",")
    }

    /// 0 is the most preferred.
    public func rank(of kind: MediaKind) -> Int {
        order.firstIndex(of: kind) ?? order.count
    }
}

/// A photo or video that could fill a day, described only by what the choice needs.
public struct ImportCandidate<ID: Hashable & Sendable>: Hashable, Sendable {
    public let id: ID
    public let day: DayKey
    public let kind: MediaKind
    /// Minutes since local midnight on `day`, when it was taken.
    public let minuteOfDay: Int

    public init(id: ID, day: DayKey, kind: MediaKind, minuteOfDay: Int) {
        self.id = id
        self.day = day
        self.kind = kind
        self.minuteOfDay = minuteOfDay
    }
}

/// Picks one clip per day: the most preferred kind, then the one taken closest to
/// the preferred time of day, or the first taken when there's no preferred time.
public enum ImportPlanner {
    public static let defaultPreferredMinute = 14 * 60

    public static func choose<ID>(
        from candidates: [ImportCandidate<ID>],
        priority: MediaPriority,
        preferredMinute: Int?
    ) -> [DayKey: ImportCandidate<ID>] {
        var best: [DayKey: ImportCandidate<ID>] = [:]
        for candidate in candidates {
            if let current = best[candidate.day],
               !isPreferred(candidate, over: current, priority: priority, preferredMinute: preferredMinute) {
                continue
            }
            best[candidate.day] = candidate
        }
        return best
    }

    /// Whether `a` should be used instead of `b`. Ties go to the earlier capture, so the
    /// result doesn't depend on the order the library returns items in.
    public static func isPreferred<ID>(
        _ a: ImportCandidate<ID>,
        over b: ImportCandidate<ID>,
        priority: MediaPriority,
        preferredMinute: Int?
    ) -> Bool {
        let rankA = priority.rank(of: a.kind), rankB = priority.rank(of: b.kind)
        if rankA != rankB { return rankA < rankB }
        if let preferredMinute {
            let distanceA = abs(a.minuteOfDay - preferredMinute), distanceB = abs(b.minuteOfDay - preferredMinute)
            if distanceA != distanceB { return distanceA < distanceB }
        }
        return a.minuteOfDay < b.minuteOfDay
    }
}

extension ExportRange {
    /// Where Auto Import's week, month or year starts until the user picks a day: the
    /// start of the current one (unlike Export, which starts at the last full one). Nil
    /// for a custom range.
    public static func importStart(for kind: Kind, today: DayKey, firstWeekday: Int) -> DayKey? {
        kind == .custom ? nil : soFar(kind, today: today, firstWeekday: firstWeekday).start
    }

    /// The start of this week, month or year up to `today`, never a whole period, so no
    /// future days are included. `custom` gives just today; the caller sets its ends.
    public static func soFar(_ kind: Kind, today: DayKey, firstWeekday: Int) -> ExportRange {
        let start = switch kind {
        case .week: ExportRange.week(containing: today, firstWeekday: firstWeekday).start
        case .month: ExportRange.month(containing: today).start
        case .year: ExportRange.year(containing: today).start
        case .custom: today
        }
        return ExportRange(from: start, to: today)
    }

    /// Groups days into runs of consecutive days, so a long list of missing days
    /// reads as a few ranges. Order and duplicates in the input don't matter.
    public static func runs(of days: [DayKey]) -> [ExportRange] {
        var runs: [ExportRange] = []
        for day in Set(days).sorted() {
            if let last = runs.last, last.end.adding(days: 1) == day {
                runs[runs.count - 1] = ExportRange(from: last.start, to: day)
            } else {
                runs.append(ExportRange(from: day, to: day))
            }
        }
        return runs
    }

    public var dayCount: Int {
        let calendar = DayKey.calendar(in: .gmt)
        return calendar.dateComponents([.day], from: start.startDate(in: .gmt), to: end.startDate(in: .gmt)).day! + 1
    }
}

/// When a photo or video was taken, in the time zone it was taken in, read from its
/// own metadata. The day is the one the photographer was in, so travel doesn't move it.
public struct CaptureTime: Hashable, Sendable {
    public let day: DayKey
    /// Minutes since midnight at the start of `day`. Past 1440 for a clip taken after
    /// midnight that still belongs to `day` because of a later day start.
    public let minuteOfDay: Int
    public let date: Date
    public let timeZone: TimeZone

    /// `dayStartsAt` is minutes after midnight, as in `DayKey(date:timeZone:dayStartsAt:)`.
    public init(date: Date, timeZone: TimeZone, dayStartsAt: Int = 0) {
        let parts = DayKey.calendar(in: timeZone).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let calendarDay = DayKey(year: parts.year!, month: parts.month!, day: parts.day!)!
        self.init(calendarDay: calendarDay, minute: parts.hour! * 60 + parts.minute!, date: date,
                  timeZone: timeZone, dayStartsAt: dayStartsAt)
    }

    private init(calendarDay: DayKey, minute: Int, date: Date, timeZone: TimeZone, dayStartsAt: Int) {
        let isBeforeDayStart = minute < dayStartsAt
        self.day = isBeforeDayStart ? calendarDay.adding(days: -1) : calendarDay
        self.minuteOfDay = isBeforeDayStart ? minute + 24 * 60 : minute
        self.date = date
        self.timeZone = timeZone
    }

    /// EXIF `DateTimeOriginal` (`2027:01:01 14:03:22`) with the optional
    /// `OffsetTimeOriginal` (`+01:00`). Without an offset the day and time are still
    /// exact; only the absolute moment falls back to `fallbackTimeZone`.
    public init?(exifDateTime: String, offset: String?, fallbackTimeZone: TimeZone, dayStartsAt: Int = 0) {
        let halves = exifDateTime.trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard halves.count == 2 else { return nil }
        let date = halves[0].split(separator: ":").compactMap { Int($0) }
        let time = halves[1].split(separator: ":").compactMap { Int($0) }
        guard date.count == 3, time.count >= 2 else { return nil }
        let zone = offset.flatMap(Self.timeZone(fromOffset:)) ?? fallbackTimeZone
        self.init(year: date[0], month: date[1], day: date[2], hour: time[0], minute: time[1],
                  second: time.count > 2 ? time[2] : 0, timeZone: zone, dayStartsAt: dayStartsAt)
    }

    /// QuickTime creation dates, such as `2027-01-01T14:03:22+0100`, which iPhones write
    /// in local time with its offset. Fractional seconds are ignored.
    public init?(iso8601 string: String, fallbackTimeZone: TimeZone, dayStartsAt: Int = 0) {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 16 else { return nil }
        let stamp = trimmed.prefix(19)
        var rest = Substring(trimmed.dropFirst(stamp.count))
        if rest.hasPrefix(".") { rest = rest.drop(while: { $0 == "." || $0.isNumber }) }

        let halves = stamp.split(separator: "T")
        guard halves.count == 2 else { return nil }
        let date = halves[0].split(separator: "-").compactMap { Int($0) }
        let time = halves[1].split(separator: ":").compactMap { Int($0) }
        guard date.count == 3, time.count >= 2 else { return nil }
        let zone = rest.isEmpty ? fallbackTimeZone : Self.timeZone(fromOffset: String(rest))
        guard let zone else { return nil }
        self.init(year: date[0], month: date[1], day: date[2], hour: time[0], minute: time[1],
                  second: time.count > 2 ? time[2] : 0, timeZone: zone, dayStartsAt: dayStartsAt)
    }

    private init?(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, timeZone: TimeZone, dayStartsAt: Int) {
        guard let key = DayKey(year: year, month: month, day: day),
              (0..<24).contains(hour), (0..<60).contains(minute), (0...60).contains(second),
              let date = DayKey.calendar(in: timeZone).date(
                from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
        else { return nil }
        self.init(calendarDay: key, minute: hour * 60 + minute, date: date, timeZone: timeZone, dayStartsAt: dayStartsAt)
    }

    /// `Z`, `+01:00`, `+0100` or `-05`.
    static func timeZone(fromOffset offset: String) -> TimeZone? {
        let text = offset.trimmingCharacters(in: .whitespaces)
        if text == "Z" { return .gmt }
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst().filter(\.isNumber)
        guard digits.count == 2 || digits.count == 4,
              let hours = Int(digits.prefix(2)), let minutes = Int(digits.count == 4 ? digits.suffix(2) : "0"),
              hours <= 14, minutes < 60
        else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}
