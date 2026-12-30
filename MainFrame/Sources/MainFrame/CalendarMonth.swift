import Foundation

/// One month of the calendar grid.
public struct CalendarMonth: Hashable, Sendable {
    public let year: Int
    public let month: Int

    public init?(year: Int, month: Int) {
        guard DayKey(year: year, month: month, day: 1) != nil else { return nil }
        self.year = year
        self.month = month
    }

    public init(containing day: DayKey) {
        self.year = day.year
        self.month = day.month
    }

    public var firstDay: DayKey { DayKey(year: year, month: month, day: 1)! }

    public var days: [DayKey] {
        (1...DayKey.daysInMonth(year: year, month: month)).map {
            DayKey(year: year, month: month, day: $0)!
        }
    }

    public func adding(months: Int) -> CalendarMonth {
        let index = year * 12 + (month - 1) + months
        return CalendarMonth(year: index / 12, month: index % 12 + 1)!
    }

    /// Empty cells before day 1, so it lands under the right weekday column.
    /// `firstWeekday` follows `Calendar`: 1 is Sunday, 2 is Monday.
    public func leadingBlanks(firstWeekday: Int) -> Int {
        (firstDay.weekday - firstWeekday + 7) % 7
    }
}
