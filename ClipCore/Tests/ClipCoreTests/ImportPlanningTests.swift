import ClipCore
import Foundation
import Testing

private func day(_ string: String) -> DayKey { DayKey(string)! }

@Suite struct MediaPriorityTests {
    @Test func defaultPrefersLivePhotoThenVideoThenPhoto() {
        #expect(MediaPriority.default.order == [.livePhoto, .video, .photo])
    }

    @Test func storageRoundTrips() {
        let priority = MediaPriority(order: [.photo, .livePhoto, .video])
        #expect(MediaPriority(storageString: priority.storageString) == priority)
    }

    @Test func incompleteOrUnknownStorageIsCompleted() {
        #expect(MediaPriority(storageString: "video,banana,video").order == [.video, .photo, .livePhoto])
        #expect(MediaPriority(storageString: "").order == MediaKind.allCases)
    }
}

@Suite struct ImportPlannerTests {
    private func candidate(_ id: Int, _ dayString: String, _ kind: MediaKind, _ hour: Int, _ minute: Int = 0) -> ImportCandidate<Int> {
        ImportCandidate(id: id, day: day(dayString), kind: kind, minuteOfDay: hour * 60 + minute)
    }

    private func choose(_ candidates: [ImportCandidate<Int>], priority: MediaPriority = .default, at minute: Int? = 14 * 60) -> [DayKey: Int] {
        ImportPlanner.choose(from: candidates, priority: priority, preferredMinute: minute).mapValues(\.id)
    }

    @Test func kindBeatsTime() {
        let picks = choose([candidate(1, "2027-01-01", .photo, 14), candidate(2, "2027-01-01", .livePhoto, 8)])
        #expect(picks[day("2027-01-01")] == 2)
    }

    @Test func closestToPreferredTimeWithinAKind() {
        let picks = choose([
            candidate(1, "2027-01-01", .livePhoto, 9),
            candidate(2, "2027-01-01", .livePhoto, 15, 30),
            candidate(3, "2027-01-01", .livePhoto, 13),
        ])
        #expect(picks[day("2027-01-01")] == 3)
    }

    @Test func withoutAPreferredTimeTheFirstTakenIsUsed() {
        let picks = choose([
            candidate(1, "2027-01-01", .livePhoto, 15),
            candidate(2, "2027-01-01", .livePhoto, 8, 30),
            candidate(3, "2027-01-01", .photo, 7),
        ], at: nil)
        // The kind still comes first; among Live Photos, the morning one.
        #expect(picks[day("2027-01-01")] == 2)
    }

    @Test func userPriorityIsRespected() {
        let picks = choose(
            [candidate(1, "2027-01-01", .livePhoto, 14), candidate(2, "2027-01-01", .photo, 20)],
            priority: MediaPriority(order: [.photo, .video, .livePhoto])
        )
        #expect(picks[day("2027-01-01")] == 2)
    }

    @Test func oneChoicePerDay() {
        let picks = choose([
            candidate(1, "2027-01-01", .photo, 10),
            candidate(2, "2027-01-02", .video, 10),
            candidate(3, "2027-01-02", .video, 23),
        ])
        #expect(picks == [day("2027-01-01"): 1, day("2027-01-02"): 2])
    }

    @Test func tiesGoToTheEarlierCaptureWhateverTheInputOrder() {
        let early = candidate(1, "2027-01-01", .photo, 13)
        let late = candidate(2, "2027-01-01", .photo, 15)
        #expect(choose([early, late])[day("2027-01-01")] == 1)
        #expect(choose([late, early])[day("2027-01-01")] == 1)
    }
}

@Suite struct ImportRangeTests {
    @Test func weekSoFarStartsOnTheFirstWeekday() {
        // 2027-01-06 is a Wednesday; with Monday first the week starts on the 4th.
        let range = ExportRange.soFar(.week, today: day("2027-01-06"), firstWeekday: 2)
        #expect(range == ExportRange(from: day("2027-01-04"), to: day("2027-01-06")))
    }

    @Test func monthAndYearSoFarEndToday() {
        #expect(ExportRange.soFar(.month, today: day("2027-03-15"), firstWeekday: 2)
            == ExportRange(from: day("2027-03-01"), to: day("2027-03-15")))
        #expect(ExportRange.soFar(.year, today: day("2027-03-15"), firstWeekday: 2)
            == ExportRange(from: day("2027-01-01"), to: day("2027-03-15")))
    }

    @Test func firstDayOfAPeriodIsJustToday() {
        #expect(ExportRange.soFar(.month, today: day("2027-02-01"), firstWeekday: 2).dayCount == 1)
    }

    @Test func dayCountSpansYearsAndLeapDays() {
        #expect(ExportRange(from: day("2028-01-01"), to: day("2028-12-31")).dayCount == 366)
        #expect(ExportRange(from: day("2026-12-30"), to: day("2027-01-02")).dayCount == 4)
    }

    @Test func runsMergeConsecutiveDays() {
        let runs = ExportRange.runs(of: [day("2027-01-05"), day("2027-01-01"), day("2027-01-02"), day("2027-01-03"), day("2027-01-02")])
        #expect(runs == [
            ExportRange(from: day("2027-01-01"), to: day("2027-01-03")),
            ExportRange(from: day("2027-01-05"), to: day("2027-01-05")),
        ])
    }

    @Test func runsCrossMonthEnds() {
        #expect(ExportRange.runs(of: [day("2027-01-31"), day("2027-02-01")]).count == 1)
        #expect(ExportRange.runs(of: []).isEmpty)
    }
}

@Suite struct CaptureTimeTests {
    private let london = TimeZone(identifier: "Europe/London")!

    @Test func exifWithOffsetUsesThatZone() throws {
        let time = try #require(CaptureTime(exifDateTime: "2027:01:01 23:30:05", offset: "-05:00", fallbackTimeZone: london))
        #expect(time.day == day("2027-01-01"))
        #expect(time.minuteOfDay == 23 * 60 + 30)
        #expect(time.timeZone.secondsFromGMT() == -5 * 3600)
        // Already 2 January in London, but the photo stays on the day it was taken.
        #expect(DayKey(date: time.date, timeZone: london) == day("2027-01-02"))
    }

    @Test func exifWithoutOffsetKeepsTheLocalDay() throws {
        let time = try #require(CaptureTime(exifDateTime: "2027:06:01 00:10:00", offset: nil, fallbackTimeZone: london))
        #expect(time.day == day("2027-06-01"))
        #expect(time.minuteOfDay == 10)
    }

    @Test func malformedExifIsRejected() {
        #expect(CaptureTime(exifDateTime: "0000:00:00 00:00:00", offset: nil, fallbackTimeZone: london) == nil)
        #expect(CaptureTime(exifDateTime: "2027:02:29 12:00:00", offset: nil, fallbackTimeZone: london) == nil)
        #expect(CaptureTime(exifDateTime: "", offset: nil, fallbackTimeZone: london) == nil)
    }

    @Test func quickTimeDates() throws {
        let local = try #require(CaptureTime(iso8601: "2027-01-01T14:03:22+0100", fallbackTimeZone: london))
        #expect(local.day == day("2027-01-01"))
        #expect(local.minuteOfDay == 14 * 60 + 3)
        #expect(local.timeZone.secondsFromGMT() == 3600)

        let utc = try #require(CaptureTime(iso8601: "2027-01-01T23:59:59.123Z", fallbackTimeZone: london))
        #expect(utc.day == day("2027-01-01"))
        #expect(utc.timeZone.secondsFromGMT() == 0)

        let noZone = try #require(CaptureTime(iso8601: "2027-01-01T08:00:00", fallbackTimeZone: london))
        #expect(noZone.timeZone == london)
        #expect(CaptureTime(iso8601: "yesterday", fallbackTimeZone: london) == nil)
    }

    @Test func fromDateUsesTheGivenZone() {
        let date = day("2027-01-02").startDate(in: .gmt).addingTimeInterval(-30 * 60) // 23:30 GMT on the 1st
        let time = CaptureTime(date: date, timeZone: .gmt)
        #expect(time.day == day("2027-01-01"))
        #expect(time.minuteOfDay == 23 * 60 + 30)
    }

    @Test func lateNightClipsBelongToTheDayBeforeTheDayStart() throws {
        let time = try #require(CaptureTime(exifDateTime: "2027:01:02 03:00:00", offset: "+00:00", fallbackTimeZone: london, dayStartsAt: 4 * 60))
        #expect(time.day == day("2027-01-01"))
        // 3am the next morning, measured from the 1st's midnight, so it's 13 hours from 2pm.
        #expect(time.minuteOfDay == 27 * 60)

        let after = try #require(CaptureTime(exifDateTime: "2027:01:02 04:00:00", offset: "+00:00", fallbackTimeZone: london, dayStartsAt: 4 * 60))
        #expect(after.day == day("2027-01-02"))
        #expect(after.minuteOfDay == 4 * 60)
    }

    @Test func dayStartAppliesToDates() {
        let date = day("2027-01-02").startDate(in: .gmt).addingTimeInterval(2 * 3600) // 2am on the 2nd
        #expect(CaptureTime(date: date, timeZone: .gmt, dayStartsAt: 3 * 60).day == day("2027-01-01"))
        #expect(CaptureTime(date: date, timeZone: .gmt).day == day("2027-01-02"))
        #expect(DayKey(date: date, timeZone: .gmt, dayStartsAt: 3 * 60) == day("2027-01-01"))
        #expect(DayKey(date: date, timeZone: .gmt, dayStartsAt: 0) == day("2027-01-02"))
        // Across a year boundary.
        let newYear = day("2027-01-01").startDate(in: .gmt).addingTimeInterval(3600)
        #expect(DayKey(date: newYear, timeZone: .gmt, dayStartsAt: 2 * 60) == day("2026-12-31"))
    }

    @Test func aLateNightClipIsFurtherFromTheAfternoonThanAnEveningOne() {
        let lateNight = ImportCandidate(id: 1, day: day("2027-01-01"), kind: .photo, minuteOfDay: 27 * 60)
        let evening = ImportCandidate(id: 2, day: day("2027-01-01"), kind: .photo, minuteOfDay: 20 * 60)
        #expect(ImportPlanner.isPreferred(evening, over: lateNight, priority: .default, preferredMinute: 14 * 60))
    }
}

@Suite struct ImportStartTests {
    private func day(_ s: String) -> DayKey { DayKey(s)! }

    @Test func startsAtTheCurrentPeriodNotTheLastFullOne() {
        let today = day("2027-03-17") // a Wednesday
        #expect(ExportRange.importStart(for: .week, today: today, firstWeekday: 2) == day("2027-03-15"))
        #expect(ExportRange.importStart(for: .month, today: today, firstWeekday: 2) == day("2027-03-01"))
        #expect(ExportRange.importStart(for: .year, today: today, firstWeekday: 2) == day("2027-01-01"))
        #expect(ExportRange.importStart(for: .custom, today: today, firstWeekday: 2) == nil)
    }

    @Test func aChosenStartRunsAWholePeriodButNotPastToday() {
        let today = day("2027-03-17")
        let earlier = ExportRange.make(.month, starting: day("2027-01-10"), customEnd: today, today: today)
        #expect(earlier.start == day("2027-01-10") && earlier.end == day("2027-02-09"))
        let current = ExportRange.make(.month, starting: day("2027-03-01"), customEnd: today, today: today)
        #expect(current.end == today)
    }
}
