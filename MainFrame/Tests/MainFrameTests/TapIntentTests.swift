import Foundation
import Testing
@testable import MainFrame

@Suite struct TapIntentTests {
    @Test func aStillTouchIsATap() {
        var intent = TapIntent()
        intent.touch(startX: 50, startY: 50, dx: 0, dy: 0)
        intent.touch(startX: 50, startY: 50, dx: 3, dy: -2)
        #expect(intent.allowsTap())
    }

    @Test func slowFastShortAndDiagonalSwipesAreNotTaps() {
        for (dx, dy) in [(12.0, 0.0), (80.0, 4.0), (-11.0, 0.0), (9.0, 9.0), (0.0, 15.0)] {
            var intent = TapIntent()
            intent.touch(startX: 50, startY: 50, dx: 0, dy: 0)
            intent.touch(startX: 50, startY: 50, dx: dx, dy: dy)
            #expect(!intent.allowsTap(), "\(dx), \(dy)")
        }
    }

    @Test func movingBackDoesntMakeItATapAgain() {
        var intent = TapIntent()
        intent.touch(startX: 50, startY: 50, dx: 40, dy: 0)
        intent.touch(startX: 50, startY: 50, dx: 1, dy: 0)
        #expect(!intent.allowsTap())
    }

    @Test func theNextTouchStartsFresh() {
        var intent = TapIntent()
        intent.touch(startX: 50, startY: 50, dx: 40, dy: 0)
        intent.touchEnded()
        intent.touch(startX: 120, startY: 80, dx: 0, dy: 0)
        #expect(intent.allowsTap())
    }

    @Test func aTouchThatStopsThePageSlidingInDoesntOpenADay() {
        var intent = TapIntent()
        let now = Date()
        intent.pageChanged(at: now)
        intent.touch(startX: 50, startY: 50, dx: 0, dy: 0)
        #expect(!intent.allowsTap(at: now.addingTimeInterval(0.2)))
        #expect(intent.allowsTap(at: now.addingTimeInterval(0.5)))
    }
}
