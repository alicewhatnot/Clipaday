import Foundation

/// A song for an export.
public struct Song: Hashable, Codable, Sendable {
    /// Where the app's copy is kept, relative to its music folder. The user's original
    /// file is never touched.
    public var path: String
    public var title: String?
    public var artist: String?
    /// The file's own name, shown when it has no title, and used to look up its BPM.
    public var fileName: String
    public var duration: Double
    /// Set for songs that come with the app, whose tempo is known. Nil for the user's own.
    public var knownBPM: Double?
    /// True for a built-in song cut to repeat without a join, so it loops with no fade.
    public var loopsSeamlessly: Bool?

    public init(path: String, title: String?, artist: String?, fileName: String, duration: Double, knownBPM: Double? = nil) {
        self.path = path
        self.title = title
        self.artist = artist
        self.fileName = fileName
        self.duration = duration
        self.knownBPM = knownBPM
    }

    /// One of the app's own songs: its tempo is known, it can't be edited, and its file is
    /// in the app rather than copied from the user.
    public var isBuiltIn: Bool { knownBPM != nil }

    /// The title from the file's details, or its file name without the extension.
    public var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
        return Self.cleanedFileName(fileName)
    }

    /// What to search the web for to find the tempo: title and artist, or the tidied file
    /// name when the file has no details.
    public var bpmSearchQuery: String {
        let hasTitle = !(title ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let parts = hasTitle ? [title, artist].compactMap { $0 }.filter { !$0.isEmpty } : [Self.cleanedFileName(fileName)]
        return (parts + ["BPM"]).joined(separator: " ")
    }

    /// "01 - My_Song (Remastered).mp3" → "My Song (Remastered)": no extension, no leading
    /// track number, underscores as spaces.
    public static func cleanedFileName(_ name: String) -> String {
        var base = (name as NSString).deletingPathExtension
        base = base.replacingOccurrences(of: "_", with: " ")
        if let range = base.range(of: #"^\s*\d{1,3}\s*[-.]?\s+"#, options: .regularExpression) {
            base.removeSubrange(range)
        }
        let tidy = base.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return tidy.isEmpty ? name : tidy
    }
}

/// A song that comes with the app, from its catalogue (`BuiltInSongs.json`). Each is cut
/// to a whole number of beats so it loops cleanly.
public struct BuiltInSong: Codable, Hashable, Sendable, Identifiable {
    public let name: String
    /// The file in the app's bundle.
    public let file: String
    public let bpm: Double
    /// Seconds, exactly as the file plays.
    public let duration: Double
    /// False for a song with no clean loop point, which fades between repeats. Missing
    /// means it loops cleanly.
    public let loops: Bool?

    public var id: String { file }

    public init(name: String, file: String, bpm: Double, duration: Double, loops: Bool? = nil) {
        self.name = name
        self.file = file
        self.bpm = bpm
        self.duration = duration
        self.loops = loops
    }

    public var song: Song {
        var song = Song(path: file, title: name, artist: nil, fileName: file, duration: duration, knownBPM: bpm)
        song.loopsSeamlessly = loops ?? true
        return song
    }
}

/// Everything about an export's timeline: the song and its tempo, where Days and the song
/// sit, the Opening and Ending, the End line and the sound levels. Fresh for each export.
public struct MusicSettings: Hashable, Codable, Sendable {
    public var song: Song?
    /// Entered by the user. Saved with the song and cleared when it's removed or replaced.
    public var bpm: Double?
    /// Where the song's start sits in the video, in seconds. Negative cuts off its
    /// beginning; positive starts it later. The file is never changed.
    public var songOffset: Double = 0
    /// When Days start, in seconds. The Opening fills the time before, or black.
    public var clipsStart: Double = 0
    /// The level of every clip's own sound in this video, times each clip's own volume.
    public var clipSound: SoundLevel = .full
    /// The song's level.
    public var musicSound: SoundLevel = .full
    /// Where the End line sits after the last clip, in seconds. The Ending, then black
    /// with the music carrying on, fill it. 0 ends the video as the last clip ends.
    public var endPadding: Double = 0

    public var opening = Bookend(side: .opening)
    public var ending = Bookend(side: .ending)
    /// True while the Opening is the length it was given when turned on (4 clips), so it
    /// follows the clip length until the user moves Days.
    public var openingIsDefaultLength = false
    /// The space turning the Opening on added before Days, taken away again when it's
    /// turned off. 0 when it filled space that was already there.
    public var openingAddedSpace: Double = 0
    /// The Opening's own length, used once it's shortened away from 0:00.
    public var openingLength: Double = 0
    /// While true the Opening fills from 0:00 to Days, and moving Days resizes it.
    public var isOpeningJoined = true
    /// The Ending's own length, used once it's shortened away from the End line.
    public var endingLength: Double = 0
    /// While true the Ending reaches the End line, and moving the line resizes it.
    public var isEndingJoined = true
    /// True while the Ending is its default length (6 beats or 3 s) and joined, so a new
    /// tempo can convert it.
    public var endingIsDefaultLength = false
    /// The space turning the Ending on added after Days, as for the Opening.
    public var endingAddedSpace: Double = 0

    /// The Opening's length when it's turned on: four clips.
    public static let openingClips = 4.0

    /// The song fading in where it starts, and out where it stops (the End line, or its
    /// own end if that's sooner). Never `fullLength`.
    public var songFadeIn: FadeOption = .none
    public var songFadeOut: FadeOption = .none
    /// Repeats the song until the End line, so it covers the Opening, Days and Ending.
    public var loopsSong = false
    /// How long each repeat fades into the next. None for built-in songs, which are cut to
    /// loop cleanly; a second for the user's own.
    public var loopFade: FadeOption = .none
    /// Clip lengths in tenths of a second even with a tempo, for an exact length. Clips
    /// then don't change in time with the music.
    public var clipsInSeconds = false

    /// The tempo clip lengths step in: twice the song's, so lengths go in half beats (for
    /// slow songs, where one beat is a long clip), or none when they're in seconds. Fades
    /// and snapping still use the song's own beats.
    public var clipBPM: Double? {
        guard !clipsInSeconds else { return nil }
        return effectiveBPM.map { $0 * 2 }
    }

    /// The clip length after the song, tempo or unit change: on the slider's steps, and
    /// never under one whole beat, so half a beat is only ever the user's own choice.
    public func clipLengthAfterTempoChange(_ length: Double) -> Double {
        let snapped = Tempo.snapped(length, bpm: clipBPM)
        guard let bpm = effectiveBPM, !clipsInSeconds else { return snapped }
        return max(snapped, Tempo.snapped(Tempo.beatLength(bpm: bpm), bpm: clipBPM))
    }

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case song, bpm, songOffset, clipsStart, clipSound, musicSound, endPadding
        case opening, ending, openingIsDefaultLength, openingAddedSpace, openingLength, isOpeningJoined, endingLength, isEndingJoined, endingIsDefaultLength, endingAddedSpace
        case songFadeIn, songFadeOut, loopsSong, loopFade, clipsInSeconds
    }

    /// What the timeline preview's sound depends on, apart from track positions (which
    /// reload it when a drag ends).
    public struct PlayerKey: Hashable, Sendable {
        let song: String?
        let clipSound: SoundLevel
        let musicSound: SoundLevel
        let opening: Bookend
        let ending: Bookend
        let songFadeIn: FadeOption
        let songFadeOut: FadeOption
        let loopsSong: Bool
        let loopFade: FadeOption
    }

    public var playerKey: PlayerKey {
        PlayerKey(
            song: song?.path, clipSound: clipSound, musicSound: musicSound, opening: opening, ending: ending,
            songFadeIn: songFadeIn, songFadeOut: songFadeOut, loopsSong: loopsSong, loopFade: loopFade
        )
    }

    /// The fade choices for the song and between its repeats: like the Opening's, without
    /// "Full Length".
    public static func songFadeChoices(bpm: Double?) -> [FadeOption] {
        FadeOption.choices(bpm: bpm).filter { $0 != .fullLength }
    }

    /// The song's fades in seconds, at most the song's length.
    public var songFadeInSeconds: Double { songFadeIn.duration(bpm: effectiveBPM, segment: song?.duration ?? 0) }
    public var songFadeOutSeconds: Double { songFadeOut.duration(bpm: effectiveBPM, segment: song?.duration ?? 0) }

    /// How long repeats overlap, in seconds: at most half the song. Zero when not looping.
    public var loopFadeSeconds: Double {
        guard loopsSong, let song else { return 0 }
        return loopFade.duration(bpm: effectiveBPM, segment: song.duration / 2)
    }

    /// Settings saved by an earlier version lack newer keys; those take their defaults
    /// rather than losing the song.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        song = try container.decodeIfPresent(Song.self, forKey: .song)
        bpm = try container.decodeIfPresent(Double.self, forKey: .bpm)
        songOffset = try container.decodeIfPresent(Double.self, forKey: .songOffset) ?? 0
        clipsStart = try container.decodeIfPresent(Double.self, forKey: .clipsStart) ?? 0
        clipSound = try container.decodeIfPresent(SoundLevel.self, forKey: .clipSound) ?? .full
        musicSound = try container.decodeIfPresent(SoundLevel.self, forKey: .musicSound) ?? .full
        endPadding = try container.decodeIfPresent(Double.self, forKey: .endPadding) ?? 0
        opening = try container.decodeIfPresent(Bookend.self, forKey: .opening) ?? Bookend(side: .opening)
        ending = try container.decodeIfPresent(Bookend.self, forKey: .ending) ?? Bookend(side: .ending)
        openingIsDefaultLength = try container.decodeIfPresent(Bool.self, forKey: .openingIsDefaultLength) ?? false
        openingAddedSpace = try container.decodeIfPresent(Double.self, forKey: .openingAddedSpace) ?? 0
        openingLength = try container.decodeIfPresent(Double.self, forKey: .openingLength) ?? 0
        isOpeningJoined = try container.decodeIfPresent(Bool.self, forKey: .isOpeningJoined) ?? true
        endingLength = try container.decodeIfPresent(Double.self, forKey: .endingLength) ?? 0
        isEndingJoined = try container.decodeIfPresent(Bool.self, forKey: .isEndingJoined) ?? true
        endingIsDefaultLength = try container.decodeIfPresent(Bool.self, forKey: .endingIsDefaultLength) ?? false
        endingAddedSpace = try container.decodeIfPresent(Double.self, forKey: .endingAddedSpace) ?? 0
        songFadeIn = try container.decodeIfPresent(FadeOption.self, forKey: .songFadeIn) ?? .none
        songFadeOut = try container.decodeIfPresent(FadeOption.self, forKey: .songFadeOut) ?? .none
        loopsSong = try container.decodeIfPresent(Bool.self, forKey: .loopsSong) ?? false
        loopFade = try container.decodeIfPresent(FadeOption.self, forKey: .loopFade) ?? .none
        clipsInSeconds = try container.decodeIfPresent(Bool.self, forKey: .clipsInSeconds) ?? false
    }

    /// The default level for clips' sound when there's music: quiet enough to hear the song.
    public static let clipSoundWithMusic = SoundLevel(volume: 0.2)

    /// The user's tempo, or a built-in song's.
    public var effectiveBPM: Double? { bpm ?? song?.knownBPM }

    /// A new song: its own tempo (if built in), starting at 0:00, and clips quieter so the
    /// music can be heard. Replacing a song keeps the clip sound level the user chose.
    /// Days, the Opening and the End line stay where they are; the song at 0:00 keeps the
    /// rule that something starts there.
    public mutating func setSong(_ new: Song) {
        let oldBPM = effectiveBPM
        if song == nil { clipSound = Self.clipSoundWithMusic }
        song = new
        bpm = nil
        songOffset = 0
        songFadeIn = .none
        songFadeOut = .none
        loopsSong = false
        loopFade = new.loopsSeamlessly == true ? .none : .seconds(1)
        tempoChanged(from: oldBPM)
    }

    /// No music: clips back at full sound. Without the Opening, Days go back to 0:00.
    public mutating func removeSong() {
        let oldBPM = effectiveBPM
        song = nil
        bpm = nil
        songOffset = 0
        songFadeIn = .none
        songFadeOut = .none
        loopsSong = false
        loopFade = .none
        if !opening.isOn { clipsStart = 0 }
        clipSound = .full
        musicSound = .full
        tempoChanged(from: oldBPM)
    }

    /// What's kept for the next export once this one is done: the sound levels, the
    /// Opening and the Ending. The song (and so its tempo) and where things were placed
    /// on the timeline aren't, so the next export starts with Days at 0:00, or after a
    /// default Opening. Without the song, clips go back to full sound, as when it's removed.
    public func keptAfterExport(clipLength: Double) -> MusicSettings {
        var kept = MusicSettings()
        kept.clipSound = song == nil ? clipSound : .full
        kept.musicSound = musicSound
        // A preference rather than part of the song, so the next song keeps it.
        kept.clipsInSeconds = clipsInSeconds
        for side in [BookendSide.opening, .ending] {
            var bookend = side == .opening ? opening : ending
            bookend.isOn = false
            bookend.fade = bookend.fade.converted(from: effectiveBPM, to: nil)
            if side == .opening { kept.opening = bookend } else { kept.ending = bookend }
        }
        kept.setOpening(opening.isOn, clipLength: clipLength)
        kept.setEnding(ending.isOn)
        return kept
    }

    // MARK: - Opening and Ending

    /// The Ending's length when it's turned on: 6 beats with a tempo, 3 s without.
    public static func defaultEndingLength(bpm: Double?) -> Double {
        bpm.map { 6 * Tempo.beatLength(bpm: $0) } ?? 3
    }

    /// Turns the Opening on or off.
    ///
    /// On: if Days start at 0:00, Days and the song move right together by four clips to
    /// make room, so they stay lined up (and any cut-off start of the song that now fits
    /// comes back). If there's already space before Days, it's filled and nothing moves.
    /// Off: the space it added is taken away again, Days and the song moving back
    /// together; space that was already there stays, black.
    public mutating func setOpening(_ isOn: Bool, clipLength: Double) {
        guard isOn != opening.isOn else { return }
        opening.isOn = isOn
        isOpeningJoined = true
        if isOn {
            if clipsStart < 0.0005 {
                let space = Self.openingClips * clipLength
                clipsStart += space
                songOffset += space
                openingAddedSpace = space
                openingIsDefaultLength = true
            } else {
                openingAddedSpace = 0
                openingIsDefaultLength = false
            }
        } else {
            let space = min(openingAddedSpace, clipsStart)
            clipsStart -= space
            songOffset -= space
            openingAddedSpace = 0
            openingIsDefaultLength = false
        }
    }

    /// Turns the Ending on or off, in the same way: on, it reaches the End line, which
    /// moves out to its default length if it was at the end of Days; off, any space it
    /// added goes again.
    public mutating func setEnding(_ isOn: Bool) {
        guard isOn != ending.isOn else { return }
        ending.isOn = isOn
        if isOn {
            isEndingJoined = true
            if endPadding < 0.0005 {
                let length = Self.defaultEndingLength(bpm: effectiveBPM)
                endPadding = length
                endingAddedSpace = length
                endingIsDefaultLength = true
            } else {
                endingAddedSpace = 0
                endingIsDefaultLength = false
            }
            endingLength = endPadding
        } else {
            endPadding -= min(endingAddedSpace, endPadding)
            endingAddedSpace = 0
            endingIsDefaultLength = false
        }
    }

    /// Keeps a default-length Opening at four clips when the clip length changes, moving
    /// Days and the song together.
    public mutating func clipLengthChanged(from old: Double, to new: Double) {
        guard opening.isOn, openingIsDefaultLength, abs(new - old) > 0.000_001 else { return }
        let delta = Self.openingClips * (new - old)
        let moved = max(-clipsStart, delta)
        clipsStart += moved
        songOffset += moved
        openingAddedSpace = max(0, openingAddedSpace + moved)
    }

    /// After a tempo is added, removed or changed: fades move to the nearest choice in the
    /// new unit, and an untouched default Ending takes its new default length.
    public mutating func tempoChanged(from oldBPM: Double?) {
        let newBPM = effectiveBPM
        guard oldBPM != newBPM else { return }
        opening.fade = opening.fade.converted(from: oldBPM, to: newBPM)
        songFadeIn = songFadeIn.converted(from: oldBPM, to: newBPM)
        songFadeOut = songFadeOut.converted(from: oldBPM, to: newBPM)
        loopFade = loopFade.converted(from: oldBPM, to: newBPM)
        ending.fade = ending.fade.converted(from: oldBPM, to: newBPM)
        if ending.isOn, endingIsDefaultLength, isEndingJoined {
            let length = Self.defaultEndingLength(bpm: newBPM)
            endingAddedSpace = max(0, endingAddedSpace + length - endPadding)
            endPadding = length
            endingLength = length
        }
    }
}

/// Tempo, and clip lengths in whole beats.
public enum Tempo {
    public static let bpmRange: ClosedRange<Double> = 20...300

    /// Reads what the user typed, in their own decimal style ("127,5" in much of Europe).
    /// Nil for anything that isn't a number in `bpmRange`.
    public static func parseBPM(_ text: String, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.isLenient = false
        guard let number = formatter.number(from: trimmed)?.doubleValue,
              number.isFinite, bpmRange.contains(number) else { return nil }
        return number
    }

    /// Seconds per beat.
    public static func beatLength(bpm: Double) -> Double { 60 / bpm }

    /// The whole numbers of beats a clip can be, within the clip length limits. Always at
    /// least one: within `bpmRange` one beat is 0.2–3 s.
    public static func beatRange(bpm: Double) -> ClosedRange<Int> {
        let beat = beatLength(bpm: bpm)
        let range = ExportSettings.clipLengthRange
        let lower = max(1, Int((range.lowerBound / beat - 1e-9).rounded(.up)))
        let upper = max(lower, Int((range.upperBound / beat + 1e-9).rounded(.down)))
        return lower...upper
    }

    /// The nearest whole number of beats to `length`, within range.
    public static func beats(nearest length: Double, bpm: Double) -> Int {
        let range = beatRange(bpm: bpm)
        let beats = Int((length / beatLength(bpm: bpm)).rounded())
        return min(max(beats, range.lowerBound), range.upperBound)
    }

    /// A clip length in beats, to the nearest half beat with `halfBeats`, otherwise the
    /// nearest whole beat (within range).
    public static func beatCount(nearest length: Double, bpm: Double, halfBeats: Bool) -> Double {
        halfBeats ? Double(beats(nearest: length, bpm: bpm * 2)) / 2 : Double(beats(nearest: length, bpm: bpm))
    }

    /// `beats × 60 / BPM`, exact. Never rounded to a tenth.
    public static func length(beats: Int, bpm: Double) -> Double {
        Double(beats) * beatLength(bpm: bpm)
    }

    /// The clip length both sliders show and set. With a tempo, the nearest whole beat;
    /// without, the nearest tenth of a second.
    public static func snapped(_ length: Double, bpm: Double?) -> Double {
        guard let bpm else { return ExportSettings.normalisedClipLength(length) }
        return ExportSettings.tidiedClipLength(Self.length(beats: beats(nearest: length, bpm: bpm), bpm: bpm))
    }
}

/// The value a clip length slider works in: tenths of a second, or beats. The export
/// screen and the music screen both use it, with one shared length, so they always agree.
public struct ClipLengthScale: Hashable, Sendable {
    public let bpm: Double?

    public init(bpm: Double?) { self.bpm = bpm }

    public var range: ClosedRange<Double> {
        guard let bpm else { return ExportSettings.clipLengthRange }
        let beats = Tempo.beatRange(bpm: bpm)
        return Double(beats.lowerBound)...Double(beats.upperBound)
    }

    public var step: Double { bpm == nil ? ExportSettings.clipLengthStep : 1 }

    /// The slider's position for a clip length.
    public func sliderValue(for length: Double) -> Double {
        guard let bpm else { return ExportSettings.normalisedClipLength(length) }
        return Double(Tempo.beats(nearest: length, bpm: bpm))
    }

    /// The clip length for a slider position, snapped.
    public func length(forSlider value: Double) -> Double {
        guard let bpm else { return ExportSettings.normalisedClipLength(value) }
        return Tempo.snapped(Tempo.length(beats: Int(value.rounded()), bpm: bpm), bpm: bpm)
    }

    /// Whole beats in `length`, when there's a tempo.
    public func beats(in length: Double) -> Int? {
        bpm.map { Tempo.beats(nearest: length, bpm: $0) }
    }
}
