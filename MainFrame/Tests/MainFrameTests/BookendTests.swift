import Foundation
import Testing
@testable import MainFrame

private func song(_ duration: Double = 60) -> Song {
    Song(path: "s.m4a", title: "Song", artist: nil, fileName: "s.m4a", duration: duration)
}

private func layout(_ music: MusicSettings, clipLength: Double = 1, count: Int = 10) -> TrackLayout {
    TrackLayout(music: music, clipLength: clipLength, clipCount: count)
}

@Suite struct DefaultExportTests {
    @Test func offMatchesTheEarlierResult() {
        let music = MusicSettings()
        let layout = layout(music)
        #expect(layout.openingRange == nil)
        #expect(layout.endingRange == nil)
        #expect(layout.videoDuration == 10)
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: 1, clipCount: 10)
        #expect(timeline.leadFrames == 0)
        #expect(timeline.frame(afterClips: music.endPadding) == timeline.totalFrames)
    }
}

@Suite struct OpeningTests {
    @Test func turningOnMakesRoomAndKeepsTheSongLinedUp() {
        var music = MusicSettings()
        music.setSong(song())
        music.songOffset = -3
        music.setOpening(true, clipLength: 0.5)
        #expect(music.clipsStart == 2, "four clips")
        #expect(music.songOffset == -1, "moved with Days, revealing more of its start")
        #expect(layout(music, clipLength: 0.5).openingRange == 0...2)
        music.setOpening(false, clipLength: 0.5)
        #expect(music.clipsStart == 0)
        #expect(music.songOffset == -3)
    }

    @Test func fillsExistingSpaceWithoutMoving() {
        var music = MusicSettings()
        music.setSong(song())
        music.clipsStart = 1.5
        music.setOpening(true, clipLength: 1)
        #expect(music.clipsStart == 1.5)
        #expect(music.songOffset == 0)
        music.setOpening(false, clipLength: 1)
        #expect(music.clipsStart == 1.5, "space that was there stays, black")
    }

    @Test func resizesWithDays() {
        var music = MusicSettings()
        music.setOpening(true, clipLength: 1)
        var tracks = layout(music)
        tracks.clipsStart = 6
        tracks.closeGap()
        #expect(tracks.openingRange == 0...6, "moving Days right lengthens it")
        tracks.clipsStart = 1
        #expect(tracks.openingRange == 0...1, "and left shortens it")
    }

    @Test func disappearsAtZeroAndComesBack() {
        var music = MusicSettings()
        music.setOpening(true, clipLength: 1)
        music.opening.background = .black
        music.opening.text = "Hello"
        var tracks = layout(music)
        tracks.clipsStart = 0
        tracks.apply(to: &music)
        #expect(layout(music).openingRange == nil)
        #expect(music.opening.isOn, "the setting stays on")
        music.clipsStart = 2
        #expect(layout(music).openingRange == 0...2)
        #expect(music.opening.background == .black)
        #expect(music.opening.text == "Hello")
    }

    @Test func followsTheClipLengthUntilAdjusted() {
        var music = MusicSettings()
        music.setSong(song())
        music.setOpening(true, clipLength: 1)
        music.clipLengthChanged(from: 1, to: 0.5)
        #expect(music.clipsStart == 2)
        #expect(music.songOffset == 2, "the song keeps its place against Days")
        music.openingIsDefaultLength = false
        music.clipLengthChanged(from: 0.5, to: 1)
        #expect(music.clipsStart == 2)
    }

    @Test func noGapRuleOnlyWithoutTheOpening() {
        var tracks = TrackLayout(clipsStart: 3, songOffset: 2, clipsDuration: 10, songDuration: 30)
        tracks.isOpeningOn = true
        #expect(tracks.closeGap() == 0)
        tracks.isOpeningOn = false
        #expect(tracks.closeGap() == 2)
    }

    @Test func beatTimingStaysWithinAFrame() {
        for bpm in [92.0, 120, 127.5] {
            let beat = 60 / bpm
            let timeline = ClipTimeline(clipsStart: 4 * beat, clipLength: beat, clipCount: 365)
            for index in 0...365 {
                let exact = (4 + Double(index)) * beat
                #expect(abs(Double(timeline.cutFrame(index)) / 30 - exact) <= 0.5 / 30)
            }
        }
    }
}

@Suite struct EndingTests {
    @Test func joinedFollowsTheEndLine() {
        var music = MusicSettings()
        music.setEnding(true)
        #expect(music.endPadding == 3)
        var tracks = layout(music)
        #expect(tracks.endingRange == 10...13)
        tracks.setEnd(15)
        #expect(tracks.endingRange == 10...15, "joined, it resizes with the line")
    }

    @Test func shortenedKeepsItsLengthAndCanJoinAgain() {
        var music = MusicSettings()
        music.setEnding(true)
        var tracks = layout(music)
        tracks.setEndingEdge(11.5)
        #expect(!tracks.isEndingJoined)
        tracks.setEnd(16)
        #expect(tracks.endingRange == 10...11.5, "keeps its length when the line moves")
        tracks.setEnd(11)
        #expect(tracks.endingRange == 10...11, "pushed shorter by the line")
        tracks.setEnd(16)
        #expect(tracks.endingRange == 10...11.5, "its own length comes back")
        let blocked = tracks.setEndingEdge(17)
        #expect(blocked, "can't go past the End line")
        #expect(tracks.isEndingJoined)
        #expect(tracks.endingRange == 10...16)
    }

    @Test func hiddenAtTheEndOfDaysAndRestored() {
        var music = MusicSettings()
        music.setEnding(true)
        music.ending.text = "Bye"
        var tracks = layout(music)
        tracks.setEnd(5)
        #expect(tracks.endPadding == 0, "never before the end of Days")
        #expect(tracks.endingRange == nil)
        tracks.setEnd(12)
        #expect(tracks.endingRange == 10...12)
    }

    @Test func movesWithDays() {
        var music = MusicSettings()
        music.setEnding(true)
        var tracks = layout(music)
        tracks.clipsStart = 2
        #expect(tracks.endingRange == 12...15)
        #expect(tracks.videoDuration == 15)
    }

    @Test func offTakesAwayOnlyTheSpaceItAdded() {
        var music = MusicSettings()
        music.endPadding = 1
        music.setEnding(true)
        #expect(music.endPadding == 1, "fills the space that was there")
        music.setEnding(false)
        #expect(music.endPadding == 1)
        var fresh = MusicSettings()
        fresh.setEnding(true)
        fresh.setEnding(false)
        #expect(fresh.endPadding == 0)
    }

    @Test func defaultLengthFollowsTheTempo() {
        var music = MusicSettings()
        music.setSong(song())
        music.setEnding(true)
        #expect(music.endPadding == 3)
        let old = music.effectiveBPM
        music.bpm = 120
        music.tempoChanged(from: old)
        #expect(abs(music.endPadding - 3) < 0.0001, "6 beats at 120")
        music.bpm = 90
        music.tempoChanged(from: 120)
        #expect(abs(music.endPadding - 4) < 0.0001)
    }
}

@Suite struct BookendTextTests {
    let locale = Locale(identifier: "en_GB")
    let zone = TimeZone(identifier: "Europe/London")!

    @Test func defaultsForEachPeriod() {
        let month = ExportRange(from: DayKey("2027-01-01")!, to: DayKey("2027-01-31")!)
        #expect(Bookend.openingDefaults(for: .month, range: month, locale: locale, timeZone: zone) == (true, "January 2027"))
        let year = ExportRange(from: DayKey("2027-01-01")!, to: DayKey("2027-12-31")!)
        #expect(Bookend.openingDefaults(for: .year, range: year, locale: locale, timeZone: zone) == (true, "2027"))
        let week = ExportRange(from: DayKey("2027-01-12")!, to: DayKey("2027-01-18")!)
        let defaults = Bookend.openingDefaults(for: .week, range: week, locale: locale, timeZone: zone)
        #expect(defaults.showsText, "text is on for every period")
        #expect(defaults.text.contains("12") && defaults.text.contains("18") && defaults.text.contains("January 2027"))
    }

    @Test func editedTextSurvivesAPeriodChange() {
        var opening = Bookend(side: .opening)
        let january = ExportRange(from: DayKey("2027-01-01")!, to: DayKey("2027-01-31")!)
        let february = ExportRange(from: DayKey("2027-02-01")!, to: DayKey("2027-02-28")!)
        opening.applyOpeningDefaults(for: .month, range: january, locale: locale, timeZone: zone)
        opening.applyOpeningDefaults(for: .month, range: february, locale: locale, timeZone: zone)
        #expect(opening.text == "February 2027", "prefilled text follows the period")
        opening.text = "Our winter"
        opening.isTextEdited = true
        opening.applyOpeningDefaults(for: .month, range: january, locale: locale, timeZone: zone)
        #expect(opening.text == "Our winter")
    }

    @Test func emptyOrHiddenTextShowsNothing() {
        var ending = Bookend(side: .ending)
        #expect(ending.shownText == nil, "off and not prefilled")
        ending.showsText = true
        ending.text = "   "
        #expect(ending.shownText == nil)
        ending.text = "The end"
        #expect(ending.shownText == "The end")
    }
}

@Suite struct FadeTests {
    @Test func fullLengthFillsTheSegment() {
        #expect(FadeOption.fullLength.duration(bpm: nil, segment: 2.5) == 2.5)
        #expect(FadeOption.none.duration(bpm: nil, segment: 2.5) == 0)
    }

    @Test func tooLongFadesForTheWholeSegmentAndComesBack() {
        let fade = FadeOption.seconds(3)
        #expect(fade.duration(bpm: nil, segment: 1.5) == 1.5)
        #expect(fade.duration(bpm: nil, segment: 4) == 3, "the choice returns when there's room")
        let shown = FadeOption.available(bpm: nil, segment: 1.5)
        #expect(shown == [.none, .seconds(0.5), .seconds(1), .fullLength])
    }

    @Test func tempoAddedOrRemoved() {
        #expect(FadeOption.seconds(2).converted(from: nil, to: 120) == .beats(4), "2 s is 4 beats at 120")
        #expect(FadeOption.seconds(0.5).converted(from: nil, to: 120) == .beats(1))
        #expect(FadeOption.beats(4).converted(from: 120, to: nil) == .seconds(2))
        #expect(FadeOption.beats(8).converted(from: 90, to: 140) == .beats(8), "a new value keeps the count")
        #expect(FadeOption.fullLength.converted(from: nil, to: 100) == .fullLength)
        var music = MusicSettings()
        music.setSong(song())
        music.ending.fade = .seconds(1)
        music.bpm = 120
        music.tempoChanged(from: nil)
        #expect(music.ending.fade == .beats(2))
    }

    @Test func beatChoicesWithATempo() {
        #expect(FadeOption.choices(bpm: 120) == [.none, .beats(1), .beats(2), .beats(4), .beats(8), .fullLength])
        #expect(FadeOption.choices(bpm: nil) == [.none, .seconds(0.5), .seconds(1), .seconds(2), .seconds(3), .fullLength])
    }
}

@Suite struct DaysSnapTests {
    /// A song with a hit every half second (120 BPM), quiet in between.
    private let waveform: Waveform = {
        var peaks = [Float](repeating: 0.05, count: 1000)
        for index in stride(from: 0, to: peaks.count, by: 50) { peaks[index] = 1 }
        return Waveform(peaks: peaks, bucketsPerSecond: 100)
    }()

    @Test func snapsToAHitInTheSongAsPlaced() {
        // Hits at 0.2, 0.7, 1.2… on the ruler. 2.04 is too far from 1.7 and 2.2.
        #expect(TrackLayout.daysSnap(2.04, songOffset: 0.2, bpm: nil, waveform: waveform, isOpeningOn: false, tolerance: 0.08, zeroTolerance: 0.2) == nil)
        let near = TrackLayout.daysSnap(2.25, songOffset: 0.2, bpm: nil, waveform: waveform, isOpeningOn: false, tolerance: 0.08, zeroTolerance: 0.2)
        #expect(near.map { abs($0 - 2.2) < 0.0001 } == true)
    }

    @Test func staysPutBetweenBeats() {
        // A wide tolerance at full zoom-out must not lock Days to every beat.
        let snap = TrackLayout.daysSnap(1.25, songOffset: 0, bpm: 120, waveform: waveform, isOpeningOn: true, tolerance: 0.08, zeroTolerance: 0.2)
        #expect(snap == nil)
    }

    @Test func beatsFollowTheSongWithoutAWaveform() {
        let snap = TrackLayout.daysSnap(1.33, songOffset: 0.3, bpm: 120, waveform: nil, isOpeningOn: false, tolerance: 0.05, zeroTolerance: 0.2)
        #expect(snap.map { abs($0 - 1.3) < 0.0001 } == true, "beats of the song, not of the ruler")
    }

    @Test func zeroOnlyWithTheOpening() {
        #expect(TrackLayout.daysSnap(0.15, songOffset: 0, bpm: nil, waveform: nil, isOpeningOn: true, tolerance: 0.05, zeroTolerance: 0.2) == 0)
        #expect(TrackLayout.daysSnap(0.15, songOffset: 0, bpm: nil, waveform: nil, isOpeningOn: false, tolerance: 0.05, zeroTolerance: 0.2) == nil)
    }
}

@Suite struct RememberedExportTests {
    private func fullDraft() -> MusicSettings {
        var music = MusicSettings()
        music.setSong(song())
        music.bpm = 120
        music.tempoChanged(from: nil)
        music.loopsSong = true
        music.musicSound = SoundLevel(volume: 0.7)
        music.clipSound = SoundLevel(volume: 0.3)
        music.setOpening(true, clipLength: 1)
        music.opening.text = "Our month"
        music.opening.isTextEdited = true
        music.opening.font = .futura
        music.opening.fade = .beats(2)
        music.clipsStart = 7.5
        music.songOffset = -1
        music.setEnding(true)
        music.ending.font = .didot
        music.endPadding = 9
        return music
    }

    @Test func everythingSurvivesSavingAndLoading() throws {
        let music = fullDraft()
        let loaded = try JSONDecoder().decode(MusicSettings.self, from: JSONEncoder().encode(music))
        #expect(loaded == music)
    }

    @Test func aMissingSongDropsOnlyTheSong() {
        let music = fullDraft()
        let kept = music.withoutMissingSong()
        #expect(kept.song == nil)
        #expect(kept.bpm == 120 && kept.loopsSong)
        #expect(kept.clipsStart == 7.5 && kept.songOffset == -1 && kept.endPadding == 9)
        #expect(kept.clipSound.volume == 0.3 && kept.musicSound.volume == 0.7)
        #expect(kept.opening == music.opening && kept.ending == music.ending)
    }
}

@Suite struct EndLineReachTests {
    @Test func stopsTenSecondsAfterTheLastThing() {
        var music = MusicSettings()
        var layout = layout(music)
        layout.setEnd(100)
        #expect(layout.videoDuration == 20, "10 s after Days")

        music.setSong(song(30))
        layout = TrackLayout(music: music, clipLength: 1, clipCount: 10)
        layout.setEnd(100)
        #expect(layout.videoDuration == 40, "10 s after the song")

        music = MusicSettings()
        music.setEnding(true)
        music.isEndingJoined = false
        music.endingLength = 4
        layout = TrackLayout(music: music, clipLength: 1, clipCount: 10)
        layout.setEnd(100)
        #expect(layout.videoDuration == 24, "10 s after a shortened Ending")
    }

    @Test func pulledBackWhenTheSongMovesEarlier() {
        var music = MusicSettings()
        music.setSong(song(30))
        var layout = TrackLayout(music: music, clipLength: 1, clipCount: 10)
        layout.setEnd(40)
        layout.setSongOffset(-15)
        layout.clampEnd()
        #expect(layout.videoDuration == 25)
    }
}

@Suite struct EndingTextDefaultTests {
    @Test func turningTheEndingOnTurnsItsTextOn() {
        var music = MusicSettings()
        music.setEnding(true)
        #expect(music.ending.showsText)
        #expect(music.ending.shownText == nil, "empty until typed, so nothing is drawn")
    }

    @Test func aChoiceTheUserMadeIsKept() {
        var music = MusicSettings()
        music.ending.showsText = false
        music.ending.isShowsTextEdited = true
        music.setEnding(true)
        #expect(!music.ending.showsText)
    }
}

@Suite struct TextChoiceSurvivesTurningOffAndOnTests {
    let week = ExportRange(from: DayKey("2027-01-12")!, to: DayKey("2027-01-18")!)

    @Test func endingTextTurnedOffStaysOff() {
        var music = MusicSettings()
        music.setEnding(true)
        music.ending.showsText = false
        music.ending.isShowsTextEdited = true
        music.setEnding(false)
        music.setEnding(true)
        #expect(!music.ending.showsText)
    }

    @Test func openingTextTurnedOffStaysOff() {
        var music = MusicSettings()
        music.setOpening(true, clipLength: 1)
        music.opening.applyOpeningDefaults(for: .week, range: week)
        music.opening.showsText = false
        music.opening.isShowsTextEdited = true
        music.setOpening(false, clipLength: 1)
        music.setOpening(true, clipLength: 1)
        music.opening.applyOpeningDefaults(for: .week, range: week)
        #expect(!music.opening.showsText)
    }
}
