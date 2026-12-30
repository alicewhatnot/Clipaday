import Foundation
import Testing
@testable import MainFrame

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.0001) -> Bool { abs(a - b) < tolerance }

@Suite struct MusicScheduleTests {
    @Test func playsOnceAndStopsAtItsEnd() {
        let schedule = MusicSchedule(offset: -2, songLength: 10, loops: false, crossfade: 0, duration: 20)
        #expect(schedule.segments.count == 1)
        #expect(schedule.segments[0].sourceStart == 2 && schedule.segments[0].at == 0 && schedule.segments[0].length == 8)
        #expect(schedule.musicEnd == 8)
    }

    @Test func loopsBackToBackToTheEndLine() {
        let schedule = MusicSchedule(offset: 1, songLength: 8, loops: true, crossfade: 0, duration: 20)
        #expect(schedule.segments.map(\.at) == [1, 9, 17])
        #expect(schedule.segments.map(\.length) == [8, 8, 3], "the last cut off at the End line")
        #expect(schedule.segments.allSatisfy { $0.track == 0 })
        #expect(schedule.musicEnd == 20)
    }

    @Test func repeatsOverlapAndFadeIntoEachOther() {
        let schedule = MusicSchedule(offset: 0, songLength: 10, loops: true, crossfade: 2, duration: 25)
        #expect(schedule.segments.map(\.at) == [0, 8, 16, 24])
        #expect(schedule.segments.map(\.track) == [0, 1, 0, 1])
        let first = schedule.segments[0], second = schedule.segments[1]
        #expect(close(schedule.gain(at: 9, in: first), 0.5), "halfway through the fade")
        #expect(close(schedule.gain(at: 9, in: second), 0.5))
        #expect(close(schedule.gain(at: 5, in: first), 1))
    }

    @Test func fadesFollowTheQuieterOfSongAndBookend() {
        let schedule = MusicSchedule(offset: 2, songLength: 30, loops: false, crossfade: 0, duration: 20,
                                     volume: 0.8, songFadeIn: 2, songFadeOut: 4, bookendFadeIn: 1, bookendFadeOut: 0)
        let play = schedule.segments[0]
        #expect(close(schedule.gain(at: 3, in: play), 0.4), "one second into a two-second fade in")
        #expect(close(schedule.gain(at: 18, in: play), 0.4), "two seconds from the end of a four-second fade out")
        #expect(schedule.breakpoints(in: play).contains(4))
        #expect(schedule.breakpoints(in: play).first == 2)
    }
}

@Suite struct LoopLayoutTests {
    private func music(loops: Bool, fade: FadeOption = .none) -> MusicSettings {
        var music = MusicSettings()
        music.setSong(Song(path: "s.m4a", title: nil, artist: nil, fileName: "s.m4a", duration: 8))
        music.loopsSong = loops
        music.loopFade = fade
        return music
    }

    @Test func aLoopingSongReachesTheEndLine() {
        let once = TrackLayout(music: music(loops: false), clipLength: 1, clipCount: 20)
        #expect(once.musicEndsEarly == 8)
        let looped = TrackLayout(music: music(loops: true), clipLength: 1, clipCount: 20)
        #expect(looped.musicEndsEarly == nil)
        #expect(looped.silentRanges.isEmpty)
        #expect(looped.songLoopPeriod == 8)
        #expect(looped.maxVideoDuration == 30, "10 s after Days; a repeat doesn't reach further")
    }

    @Test func songTimeWrapsInRepeats() {
        let looped = TrackLayout(music: music(loops: true, fade: .seconds(2)), clipLength: 1, clipCount: 20)
        #expect(looped.songLoopPeriod == 6)
        #expect(close(looped.songTime(at: 7), 1))
        #expect(close(looped.songTime(at: 3), 3))
    }

    @Test func daysSnapToBeatsOfTheRepeat() {
        // Repeats every 6.25 s; beats every 0.5 s within each.
        let snap = TrackLayout.daysSnap(6.77, songOffset: 0, bpm: 120, waveform: nil, isOpeningOn: false, tolerance: 0.05, zeroTolerance: 0, loopPeriod: 6.25)
        #expect(snap.map { close($0, 6.75) } == true)
    }

    @Test func newSongsLoopCleanlyOrWithAFade() {
        var settings = MusicSettings()
        settings.setSong(BuiltInSong(name: "Groove", file: "groove.m4a", bpm: 103, duration: 55.9).song)
        #expect(settings.song?.isBuiltIn == true)
        #expect(settings.effectiveBPM == 103)
        #expect(settings.loopFade == .none)
        settings.setSong(BuiltInSong(name: "Senses", file: "senses.m4a", bpm: 118, duration: 64.9, loops: false).song)
        #expect(settings.loopFade == .beats(2), "no clean loop point, so a fade of about a second")
        settings.setSong(Song(path: "mine.mp3", title: nil, artist: nil, fileName: "mine.mp3", duration: 30))
        #expect(settings.loopFade == .seconds(1))
        settings.bpm = 120
        settings.tempoChanged(from: nil)
        #expect(settings.loopFade == .beats(2), "a second at 120 BPM")
    }

    @Test func beatsStepInHalves() {
        var settings = MusicSettings()
        settings.bpm = 80
        #expect(settings.clipBPM == 160)
        #expect(close(Tempo.snapped(0.4, bpm: settings.clipBPM), 0.375), "half a beat at 80 BPM")
        #expect(Tempo.beatCount(nearest: 1.125, bpm: 80, halfBeats: true) == 1.5)
        #expect(close(settings.clipLengthAfterTempoChange(0.4), 0.75), "a tempo change never lands on half a beat")
        #expect(close(settings.clipLengthAfterTempoChange(1.1), 1.125), "but keeps longer half-beat lengths")
    }

    @Test func clipsCanStayInSeconds() {
        var settings = MusicSettings()
        settings.bpm = 120
        settings.clipsInSeconds = true
        #expect(settings.clipBPM == nil, "steps in tenths, whatever the tempo")
        #expect(close(settings.clipLengthAfterTempoChange(1.04), 1.0))
        #expect(settings.effectiveBPM == 120, "fades and snapping keep the tempo")
    }
}

@Suite struct TextFontTests {
    @Test func everyFontHasAName() {
        #expect(TextFont.allCases.allSatisfy { !$0.name.isEmpty })
        #expect(TextFont.system.boldFaceName == nil)
        #expect(TextFont.georgia.boldFaceName == "Georgia-Bold")
    }

    @Test func aBookendSavedBeforeFontsKeepsItsSettings() throws {
        let old = #"{"isOn":true,"background":"black","showsText":true,"text":"2027","isTextEdited":true,"isShowsTextEdited":true,"fade":{"none":{}},"fadesMusic":false}"#
        let bookend = try JSONDecoder().decode(Bookend.self, from: Data(old.utf8))
        #expect(bookend.isOn && bookend.text == "2027" && bookend.font == .system)
        var changed = bookend
        changed.font = .futura
        let again = try JSONDecoder().decode(Bookend.self, from: JSONEncoder().encode(changed))
        #expect(again.font == .futura)
    }

    @Test func theDateFontChangesTheSegmentKeyOnlyWhenNotSystem() {
        var settings = ExportSettings(clipLength: 1, ratio: .standard4x3)
        let plain = settings.segmentCacheKey(mediaPath: "a", kind: .photo, caption: ["22 Dec"])
        #expect(!plain.contains("system"), "keys cached before fonts stay the same")
        settings.timestampFont = .didot
        #expect(settings.segmentCacheKey(mediaPath: "a", kind: .photo, caption: ["22 Dec"]) != plain)
        #expect(settings.segmentCacheKey(mediaPath: "a", kind: .photo) == ExportSettings(clipLength: 1, ratio: .standard4x3).segmentCacheKey(mediaPath: "a", kind: .photo), "no date, no change")
    }
}

@Suite struct OpeningEdgeTests {
    private func layout(clipsStart: Double = 4) -> TrackLayout {
        var layout = TrackLayout(clipsStart: clipsStart, songOffset: 0, clipsDuration: 10, songDuration: nil)
        layout.isOpeningOn = true
        return layout
    }

    @Test func joinedItFillsFromZero() {
        #expect(layout().openingRange == 0...4)
    }

    @Test func shorteningLeavesBlackAtTheStart() {
        var layout = layout()
        let blocked = layout.setOpeningEdge(1.5)
        #expect(!blocked)
        #expect(!layout.isOpeningJoined)
        #expect(layout.openingRange == 1.5...4)
        // Days moving right keep its length, so the gap at the front grows.
        layout.clipsStart = 6
        #expect(layout.openingRange == 3.5...6)
        // Days moving into it cut it short.
        layout.clipsStart = 2
        #expect(layout.openingRange == 0...2)
    }

    @Test func draggingBackToZeroJoinsAgain() {
        var layout = layout()
        layout.setOpeningEdge(2)
        let blocked = layout.setOpeningEdge(-0.5)
        #expect(blocked, "past 0:00 is blocked")
        #expect(layout.isOpeningJoined && layout.openingRange == 0...4)
        layout.setOpeningEdge(2)
        layout.setOpeningEdge(0.05, snap: 0.1)
        #expect(layout.isOpeningJoined, "within the snap it joins")
    }

    @Test func itsSavedAndTurningItOnJoinsIt() throws {
        var music = MusicSettings()
        music.setOpening(true, clipLength: 1)
        var layout = TrackLayout(music: music, clipLength: 1, clipCount: 5)
        layout.setOpeningEdge(1)
        layout.apply(to: &music)
        let again = try JSONDecoder().decode(MusicSettings.self, from: JSONEncoder().encode(music))
        #expect(!again.isOpeningJoined && abs(again.openingLength - 3) < 0.0001)
        music.setOpening(false, clipLength: 1)
        music.setOpening(true, clipLength: 1)
        #expect(music.isOpeningJoined)
    }
}

@Suite struct BookendMinimumTests {
    @Test func aDraggedOpeningOrEndingNeverGoesBelowOneBeat() {
        var music = MusicSettings()
        music.song = Song(path: "s", title: nil, artist: nil, fileName: "s.m4a", duration: 60)
        music.bpm = 120
        music.setOpening(true, clipLength: 1)
        music.endPadding = 4
        music.setEnding(true)
        var layout = TrackLayout(music: music, clipLength: 1, clipCount: 5)
        #expect(abs(layout.minimumBookendLength - 0.5) < 0.0001)
        layout.setOpeningEdge(layout.clipsStart - 0.05)
        #expect(abs(layout.openingShownLength - 0.5) < 0.0001)
        layout.setEndingEdge(layout.clipsEnd + 0.01)
        #expect(abs(layout.endingShownLength - 0.5) < 0.0001)
    }

    @Test func withoutATempoItsHalfASecond() {
        #expect(TrackLayout.minimumBookendLength(bpm: nil) == 0.5)
        #expect(abs(TrackLayout.minimumBookendLength(bpm: 60) - 1) < 0.0001)
    }

    @Test func withLessRoomThanTheMinimumItFillsTheRoom() {
        var layout = TrackLayout(clipsStart: 0.3, songOffset: 0, clipsDuration: 10, songDuration: nil)
        layout.isOpeningOn = true
        layout.setOpeningEdge(0.25)
        #expect(layout.isOpeningJoined && layout.openingRange == 0...0.3)
    }
}

@Suite struct LoopNeedTests {
    /// Days 0–10 s, the Ending 10–13 s, the End line at 16 s.
    private func layout(songLength: Double, offset: Double = 0) -> TrackLayout {
        var layout = TrackLayout(clipsStart: 0, songOffset: offset, clipsDuration: 10, songDuration: songLength, endPadding: 6)
        layout.isEndingOn = true
        layout.isEndingJoined = false
        layout.endingLength = 3
        return layout
    }

    @Test func reachingTheEndLineNeedsNoLooping() {
        #expect(layout(songLength: 16).loopNeed == .notNeeded)
        #expect(layout(songLength: 40).loopNeed == .notNeeded)
        #expect(layout(songLength: 16).musicEndsBeforeContent == nil)
    }

    @Test func endingInTheBlackAfterTheContentOffersLoopingWithoutAWarning() {
        #expect(layout(songLength: 13).loopNeed == .optional, "exactly the content end")
        #expect(layout(songLength: 15).loopNeed == .optional)
        #expect(layout(songLength: 15).musicEndsBeforeContent == nil)
    }

    @Test func endingBeforeTheContentWarns() {
        #expect(layout(songLength: 12).loopNeed == .needed, "during the Ending")
        #expect(layout(songLength: 8).loopNeed == .needed, "during Days")
        #expect(layout(songLength: 8).musicEndsBeforeContent == 8)
        // A late start counts too.
        #expect(layout(songLength: 12, offset: -2).musicEndsBeforeContent == 10)
    }

    @Test func withoutTheEndingTheContentEndsWithDays() {
        var layout = layout(songLength: 11)
        layout.isEndingOn = false
        #expect(layout.contentEnd == 10 && layout.loopNeed == .optional)
    }

    @Test func aRememberedLoopRestsWhileTheSongLastsTheWholeVideo() {
        var music = MusicSettings()
        music.setSong(Song(path: "s", title: nil, artist: nil, fileName: "s.m4a", duration: 20))
        music.loopsSong = true
        #expect(!music.loopsSong(forVideoEnd: 16), "no repeat inside the video")
        #expect(music.loopsSong, "the choice is kept")
        #expect(music.loopsSong(forVideoEnd: 30), "and comes back when the video grows")
        let short = TrackLayout(music: music, clipLength: 1, clipCount: 10)
        #expect(short.songLoopPeriod == nil)
    }

    @Test func loopingSilencesTheWarning() {
        var music = MusicSettings()
        music.setSong(Song(path: "s", title: nil, artist: nil, fileName: "s.m4a", duration: 5))
        music.loopsSong = true
        let layout = TrackLayout(music: music, clipLength: 1, clipCount: 10)
        #expect(layout.loopNeed == .needed && layout.musicEndsBeforeContent == nil)
    }
}
