import ClipCore
import Testing

@Suite struct RecapTests {
    private let today = DayKey("2027-03-31")!

    private func days(_ count: Int, endingOn end: DayKey) -> [DayKey] {
        (0..<count).map { end.adding(days: -$0) }
    }

    @Test func hiddenBelowSevenClips() {
        #expect(Recap.days(from: days(6, endingOn: today), today: today).isEmpty)
        #expect(Recap.days(from: days(7, endingOn: today), today: today).count == 7)
    }

    @Test func keepsTheLatestThirtyOldestFirst() {
        let result = Recap.days(from: days(100, endingOn: today), today: today)
        #expect(result.count == 30)
        #expect(result.first == today.adding(days: -29))
        #expect(result.last == today)
        #expect(result == result.sorted())
    }

    @Test func gapsDontCountAgainstTheThirty() {
        // Every other day: the 30 most recent clips span 59 days.
        let sparse = (0..<40).map { today.adding(days: -2 * $0) }
        let result = Recap.days(from: sparse, today: today)
        #expect(result.count == 30)
        #expect(result.first == today.adding(days: -58))
    }

    @Test func futureDaysAndDuplicatesAreIgnored() {
        let filled = days(7, endingOn: today) + [today.adding(days: 1), today]
        #expect(Recap.days(from: filled, today: today).count == 7)
    }
}
