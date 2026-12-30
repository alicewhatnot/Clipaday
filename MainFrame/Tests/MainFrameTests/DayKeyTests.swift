import Foundation
import Testing
@testable import MainFrame

struct DayKeyTests {
    private let london = TimeZone(identifier: "Europe/London")!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    @Test func formatsAsPaddedISODay() {
        #expect(DayKey(year: 2027, month: 1, day: 1)!.string == "2027-01-01")
        #expect(DayKey(year: 2027, month: 12, day: 31)!.string == "2027-12-31")
    }

    @Test func parsesOnlyStrictDayStrings() {
        #expect(DayKey("2027-01-01") == DayKey(year: 2027, month: 1, day: 1))
        #expect(DayKey("2027-1-01") == nil)
        #expect(DayKey("2027-01-1") == nil)
        #expect(DayKey("27-01-01") == nil)
        #expect(DayKey("2027/01/01") == nil)
        #expect(DayKey("2027-01-01T00:00") == nil)
        #expect(DayKey("") == nil)
        #expect(DayKey("２０２７-01-01") == nil, "full-width digits must not parse")
    }

    @Test func rejectsDaysThatDontExist() {
        #expect(DayKey(year: 2027, month: 2, day: 29) == nil)
        #expect(DayKey(year: 2028, month: 2, day: 29) != nil)
        #expect(DayKey(year: 1900, month: 2, day: 29) == nil)
        #expect(DayKey(year: 2000, month: 2, day: 29) != nil)
        #expect(DayKey(year: 2027, month: 4, day: 31) == nil)
        #expect(DayKey(year: 2027, month: 13, day: 1) == nil)
        #expect(DayKey(year: 2027, month: 0, day: 1) == nil)
        #expect(DayKey(year: 2027, month: 1, day: 0) == nil)
    }

    @Test func roundTripsThroughString() throws {
        var day = try #require(DayKey(year: 2027, month: 1, day: 1))
        for _ in 0..<366 {
            #expect(DayKey(day.string) == day)
            day = day.adding(days: 1)
        }
        #expect(day.string == "2028-01-02")
    }

    @Test func usesTheTimeZoneAtCapture() {
        // 23:30 on 31 Dec 2026 in London is already 1 Jan 2027 in Tokyo.
        let instant = date("2026-12-31T23:30:00Z")
        #expect(DayKey(date: instant, timeZone: london).string == "2026-12-31")
        #expect(DayKey(date: instant, timeZone: tokyo).string == "2027-01-01")
        #expect(DayKey(date: instant, timeZone: losAngeles).string == "2026-12-31")
    }

    @Test func midnightBelongsToTheNewDay() {
        let tz = TimeZone(identifier: "Europe/London")!
        #expect(DayKey(date: date("2027-01-01T00:00:00Z"), timeZone: tz).string == "2027-01-01")
        #expect(DayKey(date: date("2026-12-31T23:59:59Z"), timeZone: tz).string == "2026-12-31")
    }

    @Test func handlesDaylightSavingChanges() {
        // Clocks go forward at 01:00 GMT on 28 March 2027 in London.
        #expect(DayKey(date: date("2027-03-28T00:30:00Z"), timeZone: london).string == "2027-03-28")
        #expect(DayKey(date: date("2027-03-28T23:30:00Z"), timeZone: london).string == "2027-03-29")
        let day = DayKey(year: 2027, month: 3, day: 27)!
        #expect(day.adding(days: 1).string == "2027-03-28")
        #expect(day.adding(days: 2).string == "2027-03-29")
    }

    @Test func storedDayDoesNotMoveWhenTravelling() throws {
        // Captured late evening in Los Angeles. Reading the stored string back gives
        // the same day; recomputing from the timestamp in Tokyo would not.
        let capturedAt = date("2027-06-15T05:00:00Z") // 22:00 on 14 June in LA
        let stored = DayKey(date: capturedAt, timeZone: losAngeles).string
        #expect(stored == "2027-06-14")
        #expect(DayKey(stored)?.string == "2027-06-14")
        #expect(DayKey(date: capturedAt, timeZone: tokyo).string == "2027-06-15")
    }

    @Test func ordersChronologically() {
        let a = DayKey("2026-12-31")!
        let b = DayKey("2027-01-01")!
        let c = DayKey("2027-01-10")!
        #expect(a < b && b < c)
        #expect([c, a, b].sorted() == [a, b, c])
    }

    @Test func addsAcrossMonthAndYearBoundaries() {
        #expect(DayKey("2027-01-31")!.adding(days: 1).string == "2027-02-01")
        #expect(DayKey("2027-01-01")!.adding(days: -1).string == "2026-12-31")
        #expect(DayKey("2028-02-28")!.adding(days: 1).string == "2028-02-29")
        #expect(DayKey("2027-01-01")!.adding(days: 365).string == "2028-01-01")
    }

    @Test func knowsItsWeekday() {
        #expect(DayKey("2027-01-01")!.weekday == 6) // Friday
        #expect(DayKey("2027-01-03")!.weekday == 1) // Sunday
    }

    @Test func codesAsAPlainString() throws {
        let day = DayKey("2027-01-01")!
        let data = try JSONEncoder().encode([day])
        #expect(String(decoding: data, as: UTF8.self) == #"["2027-01-01"]"#)
        #expect(try JSONDecoder().decode([DayKey].self, from: data) == [day])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([DayKey].self, from: Data(#"["2027-02-30"]"#.utf8))
        }
    }

    private func date(_ iso: String) -> Date {
        try! Date(iso, strategy: .iso8601)
    }
}

struct CalendarMonthTests {
    @Test func listsEveryDay() {
        #expect(CalendarMonth(year: 2027, month: 1)!.days.count == 31)
        #expect(CalendarMonth(year: 2027, month: 2)!.days.count == 28)
        #expect(CalendarMonth(year: 2028, month: 2)!.days.count == 29)
        #expect(CalendarMonth(year: 2027, month: 4)!.days.last?.string == "2027-04-30")
    }

    @Test func stepsAcrossYears() {
        let january = CalendarMonth(year: 2027, month: 1)!
        #expect(january.adding(months: -1) == CalendarMonth(year: 2026, month: 12))
        #expect(january.adding(months: 12) == CalendarMonth(year: 2028, month: 1))
        #expect(january.adding(months: 11) == CalendarMonth(year: 2027, month: 12))
        #expect(january.adding(months: -13) == CalendarMonth(year: 2025, month: 12))
    }

    @Test func placesDayOneUnderTheRightWeekday() {
        let january = CalendarMonth(year: 2027, month: 1)! // starts on a Friday
        #expect(january.leadingBlanks(firstWeekday: 1) == 5) // Sunday-first weeks
        #expect(january.leadingBlanks(firstWeekday: 2) == 4) // Monday-first weeks
        let august = CalendarMonth(year: 2027, month: 8)! // starts on a Sunday
        #expect(august.leadingBlanks(firstWeekday: 1) == 0)
        #expect(august.leadingBlanks(firstWeekday: 2) == 6)
    }

    @Test func containsItsDay() {
        #expect(CalendarMonth(containing: DayKey("2027-03-15")!) == CalendarMonth(year: 2027, month: 3))
    }
}

@Suite struct DayProgressTests {
    @Test func monthProgressCountsToday() {
        #expect(DayKey("2026-06-01")!.monthProgress == 1.0 / 30)
        #expect(DayKey("2026-06-30")!.monthProgress == 1)
        #expect(DayKey("2028-02-29")!.monthProgress == 1, "leap February")
    }

    @Test func yearProgressCountsToday() {
        #expect(DayKey("2026-01-01")!.yearProgress == 1.0 / 365)
        #expect(DayKey("2026-12-31")!.yearProgress == 1)
        #expect(DayKey("2028-12-31")!.yearProgress == 1, "leap year has 366 days")
        #expect(DayKey("2028-03-01")!.yearProgress == 61.0 / 366)
    }
}
