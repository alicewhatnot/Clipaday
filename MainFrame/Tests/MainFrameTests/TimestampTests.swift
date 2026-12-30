import MainFrame
import Foundation
import Testing

@Suite struct TimestampTests {
    let british = Locale(identifier: "en_GB")
    let day = DayKey("2026-12-22")!

    @Test func defaultIsYearThenDayAndMonth() {
        let settings = TimestampSettings()
        #expect(settings.yearLine(for: day, locale: british) == "2026")
        #expect(settings.dateLine(for: day, locale: british) == "22 Dec")
    }

    @Test func longStyle() {
        let settings = TimestampSettings(style: .long)
        #expect(settings.dateLine(for: day, locale: british) == "22nd December")
    }

    @Test func withoutTheYearItsOneLine() {
        let settings = TimestampSettings(showsYear: false, style: .long)
        #expect(settings.yearLine(for: day, locale: british) == nil)
        #expect(settings.dateLine(for: day, locale: british) == "22nd December")
    }

    @Test func withoutTheMonthTheYearGoesToo() {
        let short = TimestampSettings(showsYear: true, showsMonth: false)
        #expect(!short.includesYear)
        #expect(short.yearLine(for: day, locale: british) == nil)
        #expect(short.dateLine(for: day, locale: british) == "22")
        let long = TimestampSettings(showsMonth: false, style: .long)
        #expect(long.dateLine(for: day, locale: british) == "22nd")
    }

    @Test func hidden() {
        let settings = TimestampSettings(isShown: false)
        #expect(settings.yearLine(for: day, locale: british) == nil)
        #expect(settings.dateLine(for: day, locale: british) == nil)
    }

    @Test func ordinalsAreRight() {
        let settings = TimestampSettings(showsMonth: false, style: .long)
        let days = ["01", "02", "03", "04", "11", "12", "13", "21", "22", "23", "31"].map { DayKey("2026-05-\($0)")! }
        #expect(days.map { settings.dateLine(for: $0, locale: british)! }
            == ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "31st"])
    }
}
