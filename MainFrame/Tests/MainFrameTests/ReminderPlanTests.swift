import MainFrame
import Foundation
import Testing

@Suite struct ReminderPlanTests {
    let london = TimeZone(identifier: "Europe/London")!

    /// `yyyy-MM-ddTHH:mm` in London.
    func date(_ string: String) -> Date {
        let numbers = string.split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = london
        return calendar.date(from: DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4]
        ))!
    }

    func day(_ string: String) -> DayKey { DayKey(string)! }

    @Test func startsTodayWhenTheTimeIsStillAhead() {
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 20, minute: 0), dayStartsAt: 0,
            now: date("2027-01-10T09:00"), timeZone: london, filledDays: [], count: 3
        )
        #expect(plan.map(\.day) == [day("2027-01-10"), day("2027-01-11"), day("2027-01-12")])
        #expect(plan[0].fireComponents.hour == 20)
        #expect(plan[0].fireComponents.minute == 0)
        // Floating: follows the phone's time zone when travelling.
        #expect(plan[0].fireComponents.timeZone == nil)
    }

    @Test func startsTomorrowOnceTodaysTimeHasPassed() {
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 20, minute: 0), dayStartsAt: 0,
            now: date("2027-01-10T20:00"), timeZone: london, filledDays: [], count: 1
        )
        #expect(plan.map(\.day) == [day("2027-01-11")])
    }

    @Test func skipsDaysThatHaveAClip() {
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 20, minute: 0), dayStartsAt: 0,
            now: date("2027-01-10T09:00"), timeZone: london,
            filledDays: [day("2027-01-10"), day("2027-01-12")], count: 3
        )
        #expect(plan.map(\.day) == [day("2027-01-11"), day("2027-01-13"), day("2027-01-14")])
    }

    @Test func aReminderBeforeTheDayStartBelongsToTheDayBefore() {
        // Days start at 4am, so a 1am reminder on the 11th is for the 10th.
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 1, minute: 0), dayStartsAt: 240,
            now: date("2027-01-10T12:00"), timeZone: london,
            filledDays: [day("2027-01-10")], count: 2
        )
        #expect(plan.map(\.day) == [day("2027-01-11"), day("2027-01-12")])
        #expect(plan[0].fireComponents.day == 12)
    }

    @Test func staysUnderTheNotificationLimit() {
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 20, minute: 0), dayStartsAt: 0,
            now: date("2027-01-10T09:00"), timeZone: london, filledDays: []
        )
        #expect(plan.count == ReminderPlan.maximumCount)
        #expect(plan.count < 64)
    }

    @Test func aFullYearAheadSchedulesNothing() {
        let start = day("2027-01-10")
        let filled = Set((0..<500).map { start.adding(days: $0) })
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 20, minute: 0), dayStartsAt: 0,
            now: date("2027-01-10T09:00"), timeZone: london, filledDays: filled
        )
        #expect(plan.isEmpty)
    }

    @Test func keepsTheLocalTimeAcrossTheClockChange() {
        // UK clocks go forward on 28 March 2027.
        let plan = ReminderPlan.upcoming(
            at: ReminderTime(hour: 20, minute: 30), dayStartsAt: 0,
            now: date("2027-03-27T09:00"), timeZone: london, filledDays: [], count: 3
        )
        #expect(plan.allSatisfy { $0.fireComponents.hour == 20 && $0.fireComponents.minute == 30 })
    }
}
