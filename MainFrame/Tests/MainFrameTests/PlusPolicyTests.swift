import Foundation
import Testing
@testable import MainFrame

@Suite struct PlusPolicyTests {
    let locale = Locale(identifier: "en_GB")
    let zone = TimeZone(identifier: "Europe/London")!
    let year = ExportRange(from: DayKey("2027-01-01")!, to: DayKey("2027-12-31")!)

    private func features(_ period: ExportRange.Kind = .year, showsDate: Bool = false, music: MusicSettings = MusicSettings()) -> [PlusFeature] {
        PlusPolicy.exportFeatures(period: period, range: year, showsDate: showsDate, music: music, locale: locale, timeZone: zone)
    }

    @Test func aPlainYearIsFree() {
        #expect(features().isEmpty)
    }

    @Test func otherPeriodsAndTheDateArePlus() {
        #expect(features(.week) == [.exportPeriod])
        #expect(features(.month) == [.exportPeriod])
        #expect(features(.custom) == [.exportPeriod])
        #expect(features(showsDate: true) == [.dateOnClips])
    }

    @Test func onlyYourOwnSongsTempoIsPlus() {
        var music = MusicSettings()
        music.song = Song(path: "Rock.m4a", title: "Rock", artist: nil, fileName: "Rock.m4a", duration: 40, knownBPM: 120)
        #expect(features(music: music).isEmpty, "a built-in song keeps its tempo for free")
        music.song = Song(path: "mine.m4a", title: "Mine", artist: nil, fileName: "mine.m4a", duration: 200)
        #expect(features(music: music).isEmpty, "your own song without a tempo is free")
        music.bpm = 128
        #expect(features(music: music) == [.ownSongTempo])
    }

    @Test func theOpeningsGivenTextIsFreeButYourOwnIsPlus() {
        var music = MusicSettings()
        music.setOpening(true, clipLength: 1)
        music.opening.applyOpeningDefaults(for: .year, range: year, locale: locale, timeZone: zone)
        #expect(features(music: music).isEmpty)
        music.opening.text = "Our year"
        music.opening.isTextEdited = true
        #expect(features(music: music) == [.bookendText])
        music.opening.showsText = false
        #expect(features(music: music).isEmpty, "hidden text isn't used")
    }

    @Test func anyEndingTextIsPlus() {
        var music = MusicSettings()
        music.setEnding(true)
        #expect(features(music: music).isEmpty, "empty until typed")
        music.ending.text = "The end"
        #expect(features(music: music) == [.bookendText])
    }

    @Test func yourOwnBackgroundIsPlusOnlyWhileTheBookendIsOn() {
        var music = MusicSettings()
        music.setEnding(true)
        music.ending.background = .custom
        music.ending.media = BookendMedia(source: .library, mediaPath: "x.heic", kind: .photo)
        #expect(features(music: music) == [.bookendMedia])
        music.setEnding(false)
        #expect(features(music: music).isEmpty)
    }

    @Test func onlyACustomImportIsPlus() {
        #expect(PlusPolicy.importFeatures(period: .custom) == [.importCustomRange])
        #expect(PlusPolicy.importFeatures(period: .year).isEmpty)
        #expect(PlusPolicy.importFeatures(period: nil).isEmpty)
    }
}
