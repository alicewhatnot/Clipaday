import Foundation
import Testing
@testable import MainFrame

@Suite struct CachePolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 24 * 60 * 60) }

    @Test func keepsWhatWasUsedThisMonth() {
        #expect(!CachePolicy.shouldTrim(lastUsed: daysAgo(29), isPartial: false, now: now))
        #expect(CachePolicy.shouldTrim(lastUsed: daysAgo(31), isPartial: false, now: now))
    }

    @Test func clearsUnfinishedRendersAfterADay() {
        #expect(!CachePolicy.shouldTrim(lastUsed: daysAgo(0.5), isPartial: true, now: now), "an export may still be writing it")
        #expect(CachePolicy.shouldTrim(lastUsed: daysAgo(2), isPartial: true, now: now))
    }

    @Test func recognisesUnfinishedRenders() {
        #expect(CachePolicy.isPartial(fileName: "ab12.partial.mov"))
        #expect(!CachePolicy.isPartial(fileName: "ab12.mov"))
    }
}
