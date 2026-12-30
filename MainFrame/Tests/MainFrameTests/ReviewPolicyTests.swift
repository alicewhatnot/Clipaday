import Testing
@testable import MainFrame

@Suite struct ReviewPolicyTests {
    @Test func needsThirtyClipsAndAnExport() {
        #expect(!ReviewPolicy.shouldAsk(clipCount: 29, finishedExports: 3, lastAskedVersion: nil, currentVersion: "1.0"))
        #expect(!ReviewPolicy.shouldAsk(clipCount: 200, finishedExports: 0, lastAskedVersion: nil, currentVersion: "1.0"))
        #expect(ReviewPolicy.shouldAsk(clipCount: 30, finishedExports: 1, lastAskedVersion: nil, currentVersion: "1.0"))
    }

    @Test func asksOncePerVersion() {
        #expect(!ReviewPolicy.shouldAsk(clipCount: 40, finishedExports: 2, lastAskedVersion: "1.0", currentVersion: "1.0"))
        #expect(ReviewPolicy.shouldAsk(clipCount: 40, finishedExports: 2, lastAskedVersion: "1.0", currentVersion: "1.1"))
    }
}
