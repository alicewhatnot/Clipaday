import Testing
@testable import ClipCore

struct EntryRulesTests {
    private let today = DayKey("2027-01-10")!

    @Test func todayCanBeCapturedOrImported() {
        #expect(EntryRules.allowedActions(for: today, today: today, isFilled: false) == [.capture, .importMedia])
    }

    @Test func pastDaysCanOnlyBeBackfilledByImport() {
        let yesterday = today.adding(days: -1)
        #expect(EntryRules.allowedActions(for: yesterday, today: today, isFilled: false) == [.importMedia])
        #expect(throws: EntryRules.Violation.captureNotToday) {
            try EntryRules.validate(.capture, for: yesterday, today: today, isFilled: false)
        }
        #expect(throws: Never.self) {
            try EntryRules.validate(.importMedia, for: yesterday, today: today, isFilled: false)
        }
    }

    @Test func futureDaysAllowNothing() {
        let tomorrow = today.adding(days: 1)
        #expect(EntryRules.allowedActions(for: tomorrow, today: today, isFilled: false).isEmpty)
        #expect(throws: EntryRules.Violation.futureDay) {
            try EntryRules.validate(.importMedia, for: tomorrow, today: today, isFilled: false)
        }
    }

    @Test func aFilledDayCannotTakeASecondEntry() {
        #expect(EntryRules.allowedActions(for: today, today: today, isFilled: true).isEmpty)
        #expect(throws: EntryRules.Violation.dayAlreadyFilled) {
            try EntryRules.validate(.capture, for: today, today: today, isFilled: true)
        }
        #expect(throws: EntryRules.Violation.dayAlreadyFilled) {
            try EntryRules.validate(.importMedia, for: today.adding(days: -3), today: today, isFilled: true)
        }
    }
}

struct ReminderTimeTests {
    @Test func defaultsToEightPM() {
        #expect(ReminderTime.defaultTime.hour == 20)
        #expect(ReminderTime.defaultTime.minute == 0)
    }

    @Test func roundTripsMinutesSinceMidnight() {
        let time = ReminderTime(hour: 7, minute: 45)
        #expect(time.minutesSinceMidnight == 465)
        #expect(ReminderTime(minutesSinceMidnight: 465) == time)
    }

    @Test func wrapsOutOfRangeValues() {
        #expect(ReminderTime(minutesSinceMidnight: 1440) == ReminderTime(hour: 0, minute: 0))
        #expect(ReminderTime(minutesSinceMidnight: -1) == ReminderTime(hour: 23, minute: 59))
        #expect(ReminderTime(hour: 24, minute: 30) == ReminderTime(hour: 0, minute: 30))
    }
}
