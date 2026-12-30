import Foundation

/// A calendar day such as `2027-01-01`, independent of time zone.
///
/// An entry's day is fixed when it is created and stored as this string. It is never
/// worked out again from the timestamp, because travelling would move it to another day.
public struct DayKey: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Returns nil for dates that don't exist, such as 2027-02-29.
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), day >= 1,
              day <= Self.daysInMonth(year: year, month: month) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on for someone in `timeZone`, which is the time zone at
    /// capture. Always Gregorian, whatever calendar the user's phone is set to.
    public init(date: Date, timeZone: TimeZone) {
        let parts = Self.calendar(in: timeZone).dateComponents([.year, .month, .day], from: date)
        // Gregorian components are always present for a Date.
        self.year = parts.year!
        self.month = parts.month!
        self.day = parts.day!
    }

    /// Like `init(date:timeZone:)`, but a day runs from `dayStartsAt` minutes after
    /// midnight until the same time the next morning, so a 3am clip with a 4am start
    /// still counts as the night before. 0 means days start at midnight.
    public init(date: Date, timeZone: TimeZone, dayStartsAt: Int) {
        let parts = Self.calendar(in: timeZone).dateComponents([.hour, .minute], from: date)
        let calendarDay = DayKey(date: date, timeZone: timeZone)
        self = parts.hour! * 60 + parts.minute! < dayStartsAt ? calendarDay.adding(days: -1) : calendarDay
    }

    /// Parses the stored `yyyy-MM-dd` form. Anything else returns nil.
    public init?(_ string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// The stored form, `yyyy-MM-dd`.
    public var string: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String { string }

    public func adding(days: Int) -> DayKey {
        let calendar = Self.calendar(in: .gmt)
        let shifted = calendar.date(byAdding: .day, value: days, to: startDate(in: .gmt))!
        return DayKey(date: shifted, timeZone: .gmt)
    }

    /// Midnight at the start of this day in `timeZone`, for display and scheduling.
    public func startDate(in timeZone: TimeZone) -> Date {
        let parts = DateComponents(year: year, month: month, day: day)
        return Self.calendar(in: timeZone).date(from: parts)!
    }

    /// 1 is Sunday, 7 is Saturday, matching `Calendar`.
    public var weekday: Int {
        Self.calendar(in: .gmt).component(.weekday, from: startDate(in: .gmt))
    }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let key = DayKey(string) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a yyyy-MM-dd day: \(string)")
        }
        self = key
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }

    /// How far through the month this day is, counting the day itself: the 1st of a
    /// 30-day month is 1/30, the 30th is 1.
    public var monthProgress: Double {
        Double(day) / Double(Self.daysInMonth(year: year, month: month))
    }

    /// How far through the year this day is, counting the day itself.
    public var yearProgress: Double {
        let dayOfYear = (1..<month).reduce(day) { $0 + Self.daysInMonth(year: year, month: $1) }
        let daysInYear = (1...12).reduce(0) { $0 + Self.daysInMonth(year: year, month: $1) }
        return Double(dayOfYear) / Double(daysInYear)
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return isLeap ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
