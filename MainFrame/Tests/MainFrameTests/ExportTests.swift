import Testing
@testable import MainFrame

struct ExportRatioTests {
    @Test func recommendedFollowsThePreference() {
        #expect(ExportRatio.recommended(for: .horizontal) == [.wide16x9, .standard4x3, .classic3x2, .square])
        #expect(ExportRatio.recommended(for: .vertical) == [.tall9x16, .standard3x4, .classic2x3, .square])
    }

    @Test func othersAreEverythingElse() {
        #expect(ExportRatio.others(for: .horizontal) == [.tall9x16, .standard3x4, .classic2x3])
        #expect(ExportRatio.others(for: .vertical) == [.wide16x9, .standard4x3, .classic3x2])
        for preference in FilmingPreference.allCases {
            let all = ExportRatio.recommended(for: preference) + ExportRatio.others(for: preference)
            #expect(Set(all) == Set(ExportRatio.allCases))
            #expect(all.count == ExportRatio.allCases.count)
        }
    }

    @Test func defaultsToFourByThreeEitherWay() {
        #expect(ExportRatio.defaultRatio(for: .horizontal) == .standard4x3)
        #expect(ExportRatio.defaultRatio(for: .vertical) == .standard3x4)
    }

    @Test(arguments: [
        (ExportRatio.wide16x9, 1920, 1080),
        (.standard4x3, 1440, 1080),
        (.classic3x2, 1620, 1080),
        (.square, 1080, 1080),
        (.tall9x16, 1080, 1920),
        (.standard3x4, 1080, 1440),
        (.classic2x3, 1080, 1620),
    ])
    func renderSizes(ratio: ExportRatio, width: Int, height: Int) {
        let size = ratio.renderSize
        #expect(size.width == width && size.height == height)
        #expect(size.width % 2 == 0 && size.height % 2 == 0)
    }

    @Test func orientationMatchesShape() {
        #expect(ExportRatio.wide16x9.orientation == .horizontal)
        #expect(ExportRatio.tall9x16.orientation == .vertical)
        #expect(ExportRatio.square.orientation == .square)
    }
}

struct ExportRangeTests {
    private let wednesday = DayKey("2027-01-06")!

    @Test func weekStartsOnTheLocaleFirstWeekday() {
        let mondayFirst = ExportRange.week(containing: wednesday, firstWeekday: 2)
        #expect(mondayFirst.start.string == "2027-01-04")
        #expect(mondayFirst.end.string == "2027-01-10")
        let sundayFirst = ExportRange.week(containing: wednesday, firstWeekday: 1)
        #expect(sundayFirst.start.string == "2027-01-03")
        #expect(sundayFirst.end.string == "2027-01-09")
        #expect(mondayFirst.days.count == 7)
    }

    @Test func weekCanSpanTwoYears() {
        let range = ExportRange.week(containing: DayKey("2027-01-01")!, firstWeekday: 2)
        #expect(range.start.string == "2026-12-28")
        #expect(range.end.string == "2027-01-03")
    }

    @Test func monthAndYearCoverEveryDay() {
        #expect(ExportRange.month(containing: DayKey("2028-02-10")!).days.count == 29)
        #expect(ExportRange.year(containing: wednesday).days.count == 365)
        #expect(ExportRange.year(containing: DayKey("2028-06-01")!).days.count == 366)
    }

    @Test func rangesStartOnTheChosenDay() {
        let week = ExportRange.week(starting: wednesday)
        #expect(week.start.string == "2027-01-06")
        #expect(week.end.string == "2027-01-12")
        #expect(ExportRange.month(starting: DayKey("2027-03-15")!).end.string == "2027-04-14")
        #expect(ExportRange.month(starting: DayKey("2027-01-01")!).end.string == "2027-01-31")
        #expect(ExportRange.month(starting: DayKey("2026-12-10")!).end.string == "2027-01-09")
        #expect(ExportRange.year(starting: DayKey("2026-03-15")!).end.string == "2027-03-14")
        #expect(ExportRange.year(starting: DayKey("2026-01-01")!).end.string == "2026-12-31")
    }

    @Test func shortMonthsRunToTheirLastDay() {
        #expect(ExportRange.month(starting: DayKey("2027-01-31")!).end.string == "2027-02-28")
        #expect(ExportRange.month(starting: DayKey("2028-01-30")!).end.string == "2028-02-29")
        #expect(ExportRange.year(starting: DayKey("2028-02-29")!).end.string == "2029-02-28")
    }

    @Test func rangesStopAtToday() {
        let today = DayKey("2026-12-29")!
        let range = ExportRange.make(.month, starting: DayKey("2026-12-15")!, customEnd: today, today: today)
        #expect(range.end == today)
        let past = ExportRange.make(.year, starting: DayKey("2025-01-01")!, customEnd: today, today: today)
        #expect(past.end.string == "2025-12-31")
    }

    @Test func defaultsToThePreviousPeriod() {
        let today = DayKey("2026-12-29")! // A Tuesday.
        #expect(ExportRange.defaultStart(for: .year, today: today, firstWeekday: 2)?.string == "2025-01-01")
        #expect(ExportRange.defaultStart(for: .month, today: today, firstWeekday: 2)?.string == "2026-11-01")
        #expect(ExportRange.defaultStart(for: .week, today: today, firstWeekday: 2)?.string == "2026-12-21")
        #expect(ExportRange.defaultStart(for: .month, today: DayKey("2027-01-05")!, firstWeekday: 2)?.string == "2026-12-01")
        #expect(ExportRange.defaultStart(for: .custom, today: today, firstWeekday: 2) == nil)
    }

    @Test func customRangeIsInclusiveAndOrdered() {
        let range = ExportRange(from: DayKey("2027-01-10")!, to: DayKey("2027-01-08")!)
        #expect(range.start.string == "2027-01-08")
        #expect(range.days.map(\.string) == ["2027-01-08", "2027-01-09", "2027-01-10"])
        #expect(range.contains(DayKey("2027-01-09")!))
        #expect(!range.contains(DayKey("2027-01-11")!))
        #expect(ExportRange(from: wednesday, to: wednesday).days == [wednesday])
    }
}

struct ExportTimingTests {
    @Test func usesTheMiddleOfAClip() {
        let window = ExportTiming.window(clipLength: 1, sourceDuration: 10)
        #expect(window.start == 4.5 && window.duration == 1)
        let livePhoto = ExportTiming.window(clipLength: 1, sourceDuration: 3)
        #expect(livePhoto.start == 1 && livePhoto.duration == 1)
    }

    @Test func shortClipsAreUsedWhole() {
        let window = ExportTiming.window(clipLength: 2, sourceDuration: 0.8)
        #expect(window.start == 0 && window.duration == 0.8)
    }

    @Test func shortClipsFreezeAtTheEnd() {
        #expect(ExportTiming.freezesAtEnd(clipLength: 2, sourceDuration: 0.8))
        #expect(!ExportTiming.freezesAtEnd(clipLength: 1, sourceDuration: 3))
        #expect(!ExportTiming.freezesAtEnd(clipLength: 3, sourceDuration: 3))
        // Less than half a frame short rounds to the same frame count.
        #expect(!ExportTiming.freezesAtEnd(clipLength: 3, sourceDuration: 2.99))
        #expect(ExportTiming.freezesAtEnd(clipLength: 3, sourceDuration: 2.9))
    }

    @Test func emptyInputsGiveNothing() {
        #expect(ExportTiming.window(clipLength: 1, sourceDuration: 0) == (0, 0))
        #expect(ExportTiming.window(clipLength: 0, sourceDuration: 3) == (0, 0))
    }

    @Test func framesAtThirtyPerSecond() {
        #expect(ExportTiming.frameCount(duration: 1) == 30)
        #expect(ExportTiming.frameCount(duration: 0.5) == 15)
        #expect(ExportTiming.frameCount(duration: 0.8) == 24)
        #expect(ExportTiming.frameCount(duration: 0.001) == 1)
    }

    @Test func aFullYearAtOneSecondIsAboutSixMinutes() {
        let frames = Array(repeating: ExportTiming.frameCount(duration: 1), count: 365)
        #expect(ExportTiming.totalDuration(frameCounts: frames) == 365)
    }
}

struct ExportSettingsTests {
    private let base = ExportSettings(clipLength: 1, ratio: .standard4x3, framing: .fit)
    private let path = "Media/A.heic"

    @Test func cacheKeyIsStableForTheSameInputs() {
        #expect(base.segmentCacheKey(mediaPath: path, kind: .livePhoto) == base.segmentCacheKey(mediaPath: path, kind: .livePhoto))
    }

    @Test func cacheKeyChangesWithEveryInput() {
        let key = base.segmentCacheKey(mediaPath: path, kind: .livePhoto)
        var other = base
        other.clipLength = 2
        #expect(other.segmentCacheKey(mediaPath: path, kind: .livePhoto) != key)
        other = base
        other.ratio = .wide16x9
        #expect(other.segmentCacheKey(mediaPath: path, kind: .livePhoto) != key)
        other = base
        other.framing = .fill
        #expect(other.segmentCacheKey(mediaPath: path, kind: .livePhoto) != key)
        #expect(base.segmentCacheKey(mediaPath: "Media/B.heic", kind: .livePhoto) != key, "a replaced clip has a new path")
        #expect(base.segmentCacheKey(mediaPath: path, kind: .photo) != key)
        #expect(base.segmentCacheKey(mediaPath: path, kind: .livePhoto, quarterTurns: 1) != key, "rotating re-renders")
        #expect(base.segmentCacheKey(mediaPath: path, kind: .livePhoto, quarterTurns: 4) == key, "a full turn is no turn")
        #expect(base.segmentCacheKey(mediaPath: path, kind: .livePhoto, quarterTurns: -1)
            == base.segmentCacheKey(mediaPath: path, kind: .livePhoto, quarterTurns: 3))
    }

    @Test func clipLengthSnapsToTenthsWithinRange() {
        #expect(ExportSettings.normalisedClipLength(0.30000000000000004) == 0.3)
        #expect(ExportSettings.normalisedClipLength(0.26) == 0.3)
        #expect(ExportSettings.normalisedClipLength(0) == 0.1)
        #expect(ExportSettings.normalisedClipLength(5) == 3)
        var settings = ExportSettings(clipLength: 0.1 + 0.2, ratio: .standard4x3)
        #expect(settings.clipLength == 0.3)
        // Settings keep an exact length, so a beat isn't rounded to a tenth.
        settings.clipLength = 60 / 127.5
        #expect(abs(settings.clipLength - 60 / 127.5) < 0.000001)
        settings.clipLength = 9
        #expect(settings.clipLength == 3)
        // The key holds frames, so float noise in the length can't make the cache miss.
        settings.clipLength = 2.4
        #expect(settings.segmentCacheKey(mediaPath: "a", kind: .photo).contains("|72f|"))
    }

    @Test func audioKeyIgnoresPictureSettings() {
        let key = ExportSettings.audioCacheKey(mediaPath: path, kind: .video, frameCount: 30)
        #expect(key == ExportSettings.audioCacheKey(mediaPath: path, kind: .video, frameCount: 30))
        #expect(key != ExportSettings.audioCacheKey(mediaPath: path, kind: .video, frameCount: 31))
        #expect(key != ExportSettings.audioCacheKey(mediaPath: "Media/B.mov", kind: .video, frameCount: 30))
    }

    @Test func shortestClipStillHasFrames() {
        #expect(ExportTiming.frameCount(duration: ExportSettings.clipLengthRange.lowerBound) == 3)
    }

    @Test func cacheKeyFollowsTheDateText() {
        let key = base.segmentCacheKey(mediaPath: "a", kind: .photo)
        let dated = base.segmentCacheKey(mediaPath: "a", kind: .photo, caption: ["June 2026", "7"])
        #expect(dated != key)
        #expect(base.segmentCacheKey(mediaPath: "a", kind: .photo, caption: ["June 2026", "7th"]) != dated)
        var moved = base
        moved.timestampPosition = .topRight
        #expect(moved.segmentCacheKey(mediaPath: "a", kind: .photo, caption: ["June 2026", "7"]) != dated)
        #expect(moved.segmentCacheKey(mediaPath: "a", kind: .photo) == key, "position only matters with a date")
    }

    @Test func defaultsToOneSecondFill() {
        let settings = ExportSettings(ratio: .standard3x4)
        #expect(settings.clipLength == 1)
        #expect(settings.framing == .fill)
    }
}

@Suite struct ClipSoundTrackTests {
    @Test func aDisabledSpatialCopyIsNotMixedIn() {
        // iPhone video: stereo AAC (enabled), then spatial audio (disabled).
        #expect(ClipSoundTrack.index(enabled: [true, false]) == 0)
        #expect(ClipSoundTrack.index(enabled: [false, true]) == 1)
        #expect(ClipSoundTrack.index(enabled: [false]) == 0, "a lone track is used even if not marked enabled")
        #expect(ClipSoundTrack.index(enabled: []) == nil)
    }

    @Test func soundCachedBeforeTheFixIsRebuilt() {
        #expect(ExportSettings.audioCacheKey(mediaPath: "a", kind: .video, frameCount: 30).hasPrefix("a2|"))
    }
}

@Suite struct FramingPlacementTests {
    @Test func wideFootageInAFourByThreeExport() {
        // 16:9 in 1440x1080: Fit is 1440x810 with 135 px above and below.
        let fit = Framing.fit.placement(source: (1920, 1080), target: (1440, 1080))!
        #expect(fit.width == 1440 && fit.height == 810 && fit.x == 0 && fit.y == 135)
        // Fill scales to 1920x1080 and crops 240 px off each side.
        let fill = Framing.fill.placement(source: (1920, 1080), target: (1440, 1080))!
        #expect(fill.width == 1920 && fill.height == 1080 && fill.x == -240 && fill.y == 0)
    }

    @Test func eachClipIsPlacedByItsOwnShape() {
        // A vertical clip in the same export: Fit leaves bars at the sides instead.
        let fit = Framing.fit.placement(source: (1080, 1920), target: (1440, 1080))!
        #expect(fit.height == 1080 && abs(fit.width - 607.5) < 0.001 && abs(fit.x - 416.25) < 0.001)
        let fill = Framing.fill.placement(source: (1080, 1920), target: (1440, 1080))!
        #expect(fill.width == 1440 && fill.height == 2560 && fill.y == -740)
    }

    @Test func neverDistorted() {
        for framing in Framing.allCases {
            for source in [(4032.0, 3024.0), (3024.0, 4032.0), (1920.0, 1080.0), (1000.0, 1000.0)] {
                for target in [(1920.0, 1080.0), (1080.0, 1920.0), (1440.0, 1080.0), (1080.0, 1080.0)] {
                    let place = framing.placement(source: source, target: target)!
                    #expect(abs(place.width / place.height - source.0 / source.1) < 0.0001)
                    #expect(abs(place.x * 2 + place.width - target.0) < 0.0001, "centred")
                }
            }
        }
    }

    @Test func segmentsFromBeforeTheFixAreRebuilt() {
        #expect(ExportSettings(clipLength: 1, ratio: .standard4x3).segmentCacheKey(mediaPath: "a", kind: .video).hasPrefix("v5|"))
    }
}

@Suite struct ChosenMomentTests {
    @Test func startsAtTheChosenMoment() {
        let window = ExportTiming.window(clipLength: 1, sourceDuration: 3, chosenStart: 0.5)
        #expect(window.start == 0.5 && window.duration == 1)
    }

    @Test func movesBackOnlyEnoughToFitBeforeTheEnd() {
        #expect(ExportTiming.window(clipLength: 1, sourceDuration: 3, chosenStart: 2.8).start == 2)
        #expect(ExportTiming.window(clipLength: 1, sourceDuration: 3, chosenStart: -1).start == 0)
        // A clip shorter than the length is used whole, wherever the moment is.
        #expect(ExportTiming.window(clipLength: 5, sourceDuration: 3, chosenStart: 1).start == 0)
    }

    @Test func withoutAMomentItUsesTheMiddle() {
        #expect(ExportTiming.window(clipLength: 1, sourceDuration: 3).start == 1)
    }

    @Test func theMomentIsInTheCacheKeysOnlyWhenChosen() {
        let settings = ExportSettings(clipLength: 1, ratio: .standard4x3)
        let middle = settings.segmentCacheKey(mediaPath: "a.mov", kind: .video)
        #expect(!middle.contains("@"), "keys from before moments stay valid")
        let chosen = settings.segmentCacheKey(mediaPath: "a.mov", kind: .video, chosenStart: 0.5)
        #expect(chosen != middle && chosen != settings.segmentCacheKey(mediaPath: "a.mov", kind: .video, chosenStart: 0.6))
        #expect(ExportSettings.audioCacheKey(mediaPath: "a.mov", kind: .video, frameCount: 30)
            != ExportSettings.audioCacheKey(mediaPath: "a.mov", kind: .video, frameCount: 30, chosenStart: 0))
    }
}
