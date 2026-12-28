import ClipCore
import Testing

@Suite struct RecapTests {
    @Test func shortRangesAreShownWhole() {
        #expect(Recap.sample([1, 2, 3]) == [1, 2, 3])
        #expect(Recap.sample(Array(1...60)) == Array(1...60))
    }

    @Test func longRangesAreSpreadEvenlyIncludingBothEnds() {
        let year = Array(1...365)
        let sample = Recap.sample(year)
        #expect(sample.count == Recap.maximumFrames)
        #expect(sample.first == 1)
        #expect(sample.last == 365)
        #expect(sample == sample.sorted(), "stays in order")
        #expect(Set(sample).count == sample.count, "no still twice")
    }

    @Test func edgeLimits() {
        #expect(Recap.sample([1, 2, 3], limit: 1) == [1])
        #expect(Recap.sample([1, 2, 3], limit: 0).isEmpty)
        #expect(Recap.sample([Int]()).isEmpty)
    }
}
