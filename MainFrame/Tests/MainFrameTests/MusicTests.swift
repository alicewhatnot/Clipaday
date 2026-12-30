import Foundation
import Testing
@testable import MainFrame

struct TempoTests {
    @Test func readsTheUsersDecimalStyle() {
        #expect(Tempo.parseBPM("127.5", locale: Locale(identifier: "en_GB")) == 127.5)
        #expect(Tempo.parseBPM("127,5", locale: Locale(identifier: "fr_FR")) == 127.5)
        #expect(Tempo.parseBPM(" 120 ", locale: Locale(identifier: "en_GB")) == 120)
    }

    @Test func rejectsTemposOutOfRange() {
        let locale = Locale(identifier: "en_GB")
        #expect(Tempo.parseBPM("19.9", locale: locale) == nil)
        #expect(Tempo.parseBPM("300.1", locale: locale) == nil)
        #expect(Tempo.parseBPM("20", locale: locale) == 20)
        #expect(Tempo.parseBPM("300", locale: locale) == 300)
        #expect(Tempo.parseBPM("fast", locale: locale) == nil)
        #expect(Tempo.parseBPM("", locale: locale) == nil)
    }

    @Test func snapsToWholeBeatsWithinTheLimits() {
        // 120 BPM: a beat is 0.5 s, so 1 to 6 beats fit in 0.1–3 s.
        #expect(Tempo.beatRange(bpm: 120) == 1...6)
        #expect(Tempo.snapped(1.1, bpm: 120) == 1)
        #expect(Tempo.snapped(1.3, bpm: 120) == 1.5)
        #expect(Tempo.snapped(9, bpm: 120) == 3)
        // 300 BPM: 0.2 s beats, 1 to 15.
        #expect(Tempo.beatRange(bpm: 300) == 1...15)
        // 20 BPM: one 3 s beat is all that fits.
        #expect(Tempo.beatRange(bpm: 20) == 1...1)
        #expect(Tempo.snapped(0.5, bpm: 20) == 3)
    }

    @Test func keepsTheExactBeatLength() {
        let length = Tempo.snapped(1, bpm: 127.5)
        #expect(abs(length - 2 * 60 / 127.5) < 0.000001)
        #expect(length != 0.9, "never rounded to a tenth")
    }

    @Test func withoutATempoRoundsToATenth() {
        #expect(Tempo.snapped(60 / 127.5 * 2, bpm: nil) == 0.9)
    }
}

struct ClipLengthScaleTests {
    @Test func bothSlidersAgreeOnOneLength() {
        // The export screen and the music screen each turn the shared length into a slider
        // position and back. Whichever moves, the other shows the same.
        for bpm in [nil, 92.0, 120.0, 127.5] {
            let scale = ClipLengthScale(bpm: bpm)
            var shared = 1.0
            shared = scale.length(forSlider: scale.sliderValue(for: shared))
            let fromExport = scale.length(forSlider: scale.range.upperBound)
            shared = fromExport
            #expect(scale.length(forSlider: scale.sliderValue(for: shared)) == shared)
            let fromMusic = scale.length(forSlider: scale.range.lowerBound)
            shared = fromMusic
            #expect(scale.sliderValue(for: shared) == scale.range.lowerBound)
        }
    }

    @Test func stepsInBeatsWithATempo() {
        let scale = ClipLengthScale(bpm: 120)
        #expect(scale.step == 1)
        #expect(scale.range == 1...6)
        #expect(scale.sliderValue(for: 1.5) == 3)
        #expect(scale.length(forSlider: 3) == 1.5)
        #expect(scale.beats(in: 1.5) == 3)
        #expect(ClipLengthScale(bpm: nil).step == 0.1)
        #expect(ClipLengthScale(bpm: nil).beats(in: 1) == nil)
    }
}

struct MusicSettingsTests {
    private let song = Song(path: "a.m4a", title: "Song", artist: "Band", fileName: "a.m4a", duration: 200)

    @Test func addingMusicTurnsClipsDown() {
        var music = MusicSettings()
        #expect(music.clipSound == .full)
        music.setSong(song)
        #expect(music.clipSound.effective == 0.2)
        music.clipSound = SoundLevel(volume: 0.5)
        music.bpm = 120
        music.songOffset = -3
        music.setSong(song)
        #expect(music.clipSound.effective == 0.5, "replacing keeps the chosen level")
        #expect(music.bpm == nil)
        #expect(music.songOffset == 0)
        music.removeSong()
        #expect(music.clipSound == .full)
    }

    @Test func survivesSavingAndLoading() throws {
        var music = MusicSettings()
        music.setSong(song)
        music.bpm = 127.5
        music.clipsStart = 1.25
        music.songOffset = -0.5
        let data = try JSONEncoder().encode(music)
        #expect(try JSONDecoder().decode(MusicSettings.self, from: data) == music)
    }

    @Test func readsSettingsSavedBeforeNewerKeys() throws {
        let old = #"{"songOffset":-2,"clipsStart":1,"clipSound":{"isMuted":false,"volume":0.2}}"#
        let music = try JSONDecoder().decode(MusicSettings.self, from: Data(old.utf8))
        #expect(music.clipsStart == 1)
        #expect(music.musicSound == .full)
        #expect(music.endPadding == 0)
    }

    @Test func builtInSongsCarryTheirTempo() {
        var music = MusicSettings()
        music.setSong(Song(path: "b.m4a", title: nil, artist: nil, fileName: "b.m4a", duration: 100, knownBPM: 100))
        #expect(music.effectiveBPM == 100)
        music.bpm = 120
        #expect(music.effectiveBPM == 120)
    }

    @Test func namesSongsWithoutDetailsByTheirFile() {
        let plain = Song(path: "c.mp3", title: nil, artist: nil, fileName: "03 - My_Song (Live).mp3", duration: 10)
        #expect(plain.displayTitle == "My Song (Live)")
        #expect(plain.bpmSearchQuery == "My Song (Live) BPM")
        #expect(song.bpmSearchQuery == "Song Band BPM")
        #expect(song.displayTitle == "Song")
    }
}
