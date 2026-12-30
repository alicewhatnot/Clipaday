import Testing
@testable import MainFrame

struct TrackLayoutTests {
    @Test func trimmedSongStartsPartWayThrough() {
        let layout = TrackLayout(clipsStart: 0, songOffset: -12, clipsDuration: 60, songDuration: 200)
        #expect(layout.trimmedSongStart == 12)
        #expect(layout.musicRange == 0...60)
        #expect(layout.silentRanges.isEmpty)
        #expect(layout.musicEndsEarly == nil)
    }

    @Test func delayedSongLeavesSilenceFirst() {
        let layout = TrackLayout(clipsStart: 0, songOffset: 4, clipsDuration: 60, songDuration: 200)
        #expect(layout.musicRange == 4...60)
        #expect(layout.silentRanges == [0...4])
        #expect(layout.trimmedSongStart == 0)
    }

    @Test func shortSongEndsBeforeTheVideo() {
        let layout = TrackLayout(clipsStart: 0, songOffset: 0, clipsDuration: 365, songDuration: 200)
        #expect(layout.musicEndsEarly == 200)
        #expect(layout.silentRanges == [200...365])
        #expect(layout.videoDuration == 365)
    }

    @Test func clipsStartingLaterLengthenTheVideo() {
        let layout = TrackLayout(clipsStart: 2.5, songOffset: 0, clipsDuration: 10, songDuration: 200)
        #expect(layout.videoDuration == 12.5)
        #expect(layout.musicRange == 0...12.5, "the music stops when the clips do")
    }

    @Test func neverLeavesAGapBeforeBoth() {
        var layout = TrackLayout(clipsStart: 3, songOffset: 5, clipsDuration: 10, songDuration: 200)
        let shift = layout.closeGap()
        #expect(shift == 3)
        #expect(layout.clipsStart == 0)
        #expect(layout.songOffset == 2, "still lined up with each other")
        var trimmed = TrackLayout(clipsStart: 3, songOffset: -1, clipsDuration: 10, songDuration: 200)
        #expect(trimmed.closeGap() == 0)
        var noSong = TrackLayout(clipsStart: 3, songOffset: 0, clipsDuration: 10, songDuration: nil)
        #expect(noSong.closeGap() == 3)
        #expect(noSong.clipsStart == 0)
    }

    @Test func nudgingEarlierFromTheStartMovesTheSongLater() {
        var layout = TrackLayout(clipsStart: 0.005, songOffset: 0, clipsDuration: 10, songDuration: 200)
        layout.nudgeClips(by: -0.01)
        #expect(layout.clipsStart == 0)
        #expect(abs(layout.songOffset - 0.005) < 1e-9)
        layout.nudgeClips(by: 0.01)
        // Back to the same alignment, with the gap closed.
        #expect(abs((layout.clipsStart - layout.songOffset) - 0.005) < 1e-9)
        #expect(min(layout.clipsStart, layout.songOffset) <= 0.000_000_001)
    }

    @Test func endDefaultsToTheLastClipAndCanRunOn() {
        var layout = TrackLayout(clipsStart: 1, songOffset: 0, clipsDuration: 10, songDuration: 30)
        #expect(layout.videoDuration == 11)
        layout.setEnd(14.5)
        #expect(layout.endPadding == 3.5)
        #expect(layout.videoDuration == 14.5)
        #expect(layout.musicRange == 0...14.5, "the music carries on to the end")
        layout.setEnd(5)
        #expect(layout.videoDuration == 11, "never before the last clip ends")
        layout.setEnd(11.05, snap: 0.1)
        #expect(layout.endPadding == 0)
    }

    @Test func projectCoversTheWholeSong() {
        let trimmed = TrackLayout(clipsStart: 0, songOffset: -5, clipsDuration: 10, songDuration: 30)
        #expect(trimmed.projectRange == -5...25)
        let short = TrackLayout(clipsStart: 0, songOffset: 2, clipsDuration: 10, songDuration: 3)
        #expect(short.projectRange == 0...10)
    }

    @Test func songCanAlwaysBeDraggedBack() {
        var layout = TrackLayout(clipsStart: 0, songOffset: 0, clipsDuration: 10, songDuration: 30)
        layout.setSongOffset(-100)
        #expect(layout.songOffset == -29.5)
        layout.setSongOffset(100)
        #expect(layout.songOffset == 9.5)
    }
}

struct TimelineViewportTests {
    @Test func opensShowingTheWholeVideo() {
        let viewport = TimelineViewport(total: 365)
        #expect(viewport.start == 0)
        #expect(viewport.visibleDuration == 365)
    }

    @Test func zoomKeepsTheAnchorInPlace() {
        var viewport = TimelineViewport(total: 100)
        viewport.zoom(by: 4, around: 50)
        #expect(viewport.visibleDuration == 25)
        #expect(viewport.start == 37.5)
        viewport.zoom(by: 1000, around: 40)
        #expect(viewport.visibleDuration == TimelineViewport.minimumVisible)
        #expect(viewport.contains(40))
        viewport.zoom(by: 0.0001, around: 40)
        #expect(viewport.visibleDuration == 100)
        #expect(viewport.start == 0)
    }

    @Test func staysWithinTheVideo() {
        var viewport = TimelineViewport(total: 100)
        viewport.zoom(by: 10, around: 99)
        #expect(viewport.end <= 100)
        // At most half a screen of empty space past either end, so an end can be centred.
        viewport.scroll(toStart: -20)
        #expect(viewport.start == -viewport.visibleDuration / 2)
        viewport.centre(on: 100)
        #expect(viewport.end == 100 + viewport.visibleDuration / 2)
    }

    @Test func scrollsBackToShowACutOffSongStart() {
        var viewport = TimelineViewport(total: 100)
        viewport.setTotal(100, lowerBound: -12)
        viewport.zoom(by: 10, around: 0)
        viewport.scroll(toStart: -50)
        #expect(viewport.start == -12 - viewport.visibleDuration / 2)
        viewport.fit()
        #expect(viewport.start == -12, "fitting shows the whole project, the hidden part too")
        #expect(viewport.visibleDuration == 112)
    }

    @Test func highlightStaysWideEnoughToDrag() {
        var viewport = TimelineViewport(total: 365)
        viewport.zoom(by: 1000, around: 0)
        let highlight = viewport.highlight(minimumWidth: 0.08)
        #expect(highlight.width == 0.08)
        #expect(highlight.start == 0)
        viewport.fit()
        #expect(viewport.highlight(minimumWidth: 0.08).width == 1)
    }
}

struct RulerScaleTests {
    @Test func labelsFollowTheZoom() {
        #expect(RulerScale.step(visibleDuration: 365, width: 360) == 120)
        #expect(RulerScale.step(visibleDuration: 10, width: 360) == 2)
        #expect(RulerScale.step(visibleDuration: 1.5, width: 360) == 0.5)
        #expect(RulerScale.label(65, step: 5) == "1:05")
        #expect(RulerScale.label(1.5, step: 0.5) == "0:01.5")
        #expect(RulerScale.label(1.25, step: 0.05) == "0:01.25")
    }
}

struct WaveformTests {
    /// Quiet, with a loud hit at 1.0 s.
    private let waveform: Waveform = {
        var peaks = [Float](repeating: 0.05, count: 300)
        peaks[100] = 0.9
        peaks[101] = 0.5
        return Waveform(peaks: peaks, bucketsPerSecond: 100)
    }()

    @Test func snapsToAStrongHitNearby() {
        #expect(waveform.strongPeak(near: 1.03) == 1.0)
        #expect(waveform.strongPeak(near: 0.97) == 1.0)
    }

    @Test func leavesItWhenNothingIsClose() {
        #expect(waveform.strongPeak(near: 1.5) == nil)
        #expect(waveform.strongPeak(near: 1.2) == nil)
    }

    @Test func peaksCoverAnyZoom() {
        #expect(waveform.peak(from: 0.9, to: 1.1) == 0.9)
        #expect(waveform.peak(from: 2, to: 2.5) == 0.05)
        #expect(waveform.duration == 3)
    }
}

@Suite struct OpeningViewTests {
    @Test func shortDaysAreCentredAtThirtyPercent() {
        var viewport = TimelineViewport(total: 100)
        viewport.frame(40...46)
        #expect(abs(viewport.visibleDuration - 20) < 1e-9)
        #expect(abs((viewport.start + viewport.end) / 2 - 43) < 1e-9)
    }

    @Test func daysAtZeroAreCentredWithEmptySpaceBefore() {
        var viewport = TimelineViewport(total: 100)
        viewport.setTotal(100, lowerBound: -2)
        viewport.frame(0...6)
        #expect(abs((viewport.start + viewport.end) / 2 - 3) < 1e-9)
        #expect(viewport.start < viewport.lowerBound, "empty space shown before the project")
        // The highlight is the visible part of the bar, starting at its left edge.
        let highlight = viewport.highlight(minimumWidth: 0)
        #expect(highlight.start == 0)
        #expect(abs(highlight.width - (viewport.end - viewport.lowerBound) / viewport.span) < 1e-9)
    }

    @Test func longDaysKeepTheFittedView() {
        var viewport = TimelineViewport(total: 100)
        viewport.frame(0...50)
        #expect(viewport.start == 0 && viewport.visibleDuration == 100)
        #expect(viewport.overscroll == 0, "no empty space when everything is shown")
    }

    @Test func highlightMatchesTheVisibleSection() {
        var viewport = TimelineViewport(total: 100)
        viewport.show(50, visible: 20)
        let highlight = viewport.highlight(minimumWidth: 0)
        #expect(abs(highlight.start - 0.4) < 1e-9 && abs(highlight.width - 0.2) < 1e-9)
    }
}
