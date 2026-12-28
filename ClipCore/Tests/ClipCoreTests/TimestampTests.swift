import ClipCore
import Foundation
import Testing

@Suite struct TimestampTests {
    let british = Locale(identifier: "en_GB")
    let day = DayKey("2026-06-07")!

    @Test func defaultIsMonthAndYearThenTheDay() {
        #expect(TimestampSettings().lines(for: day, rangeKind: .year, locale: british) == ["June 2026", "7"])
    }

    @Test func dayCarriesTheMonthWhenTheTopLineDoesNot() {
        let settings = TimestampSettings(showsMonth: false)
        #expect(settings.lines(for: day, rangeKind: .year, locale: british) == ["2026", "7 Jun"])
    }

    @Test func longDayIsAnOrdinal() {
        var settings = TimestampSettings(showsMonth: false, dayStyle: .long)
        #expect(settings.lines(for: day, rangeKind: .year, locale: british) == ["2026", "7th of June"])
        settings.showsMonth = true
        #expect(settings.lines(for: day, rangeKind: .year, locale: british) == ["June 2026", "7th"])
    }

    @Test func aMonthExportNeverRepeatsTheMonthOnTheDay() {
        let first = DayKey("2026-06-01")!
        let short = TimestampSettings(showsYear: false, showsMonth: false)
        #expect(short.lines(for: first, rangeKind: .month, locale: british) == ["1"])
        let long = TimestampSettings(showsYear: false, showsMonth: false, dayStyle: .long)
        #expect(long.lines(for: first, rangeKind: .month, locale: british) == ["1st"])
    }

    @Test func eachPartCanBeTurnedOff() {
        #expect(TimestampSettings(showsDay: false).lines(for: day, rangeKind: .year, locale: british) == ["June 2026"])
        #expect(TimestampSettings(showsYear: false).lines(for: day, rangeKind: .week, locale: british) == ["June", "7"])
        let none = TimestampSettings(showsYear: false, showsMonth: false, showsDay: false)
        #expect(!none.isVisible)
        #expect(none.lines(for: day, rangeKind: .year, locale: british).isEmpty)
    }

    @Test func ordinalsAreRight() {
        let settings = TimestampSettings(showsYear: false, showsMonth: false, dayStyle: .long)
        let days = ["01", "02", "03", "04", "11", "12", "13", "21", "22", "23", "31"].map { DayKey("2026-05-\($0)")! }
        #expect(days.map { settings.lines(for: $0, rangeKind: .month, locale: british)[0] }
            == ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "31st"])
    }
}
