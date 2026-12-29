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

    public init(path: String, title: String?, artist: String?, fileName: String, duration: Double, knownBPM: Double? = nil) {
        self.path = path
        self.title = title
        self.artist = artist
        self.fileName = fileName
        self.duration = duration
        self.knownBPM = knownBPM
    }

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

/// The music for an export, kept between visits to the export screen.
public struct MusicSettings: Hashable, Codable, Sendable {
    public var song: Song?
    /// Entered by the user. Saved with the song and cleared when it's removed or replaced.
    public var bpm: Double?
    /// Where the song's start sits in the video, in seconds. Negative cuts off its
    /// beginning; positive starts it later. The file is never changed.
    public var songOffset: Double = 0
    /// When the first clip starts, in seconds. Black until then.
    public var clipsStart: Double = 0
    /// The level of every clip's own sound in this video, times each clip's own volume.
    public var clipSound: SoundLevel = .full
    /// The song's level.
    public var musicSound: SoundLevel = .full
    /// Seconds the video runs on after the last clip, in black, with the music carrying
    /// on. 0 ends it as the last clip ends.
    public var endPadding: Double = 0
    /// True while the Opening is the length it was given when turned on (4 clips), so it
    /// follows the clip length until the user moves Days.
    public var openingIsDefaultLength = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case song, bpm, songOffset, clipsStart, clipSound, musicSound, endPadding
    }

    /// What the timeline preview's sound depends on, apart from track positions (which
    /// reload it when a drag ends).
    public struct PlayerKey: Hashable, Sendable {
        let song: String?
        let clipSound: SoundLevel
        let musicSound: SoundLevel
    }

    public var playerKey: PlayerKey {
        PlayerKey(song: song?.path, clipSound: clipSound, musicSound: musicSound)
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
    }

    /// The default level for clips' sound when there's music: quiet enough to hear the song.
    public static let clipSoundWithMusic = SoundLevel(volume: 0.2)

    /// The user's tempo, or a built-in song's.
    public var effectiveBPM: Double? { bpm ?? song?.knownBPM }

    /// A new song: its own tempo (if built in), the tracks back at the start, and clips
    /// quieter so the music can be heard. Replacing a song keeps the clip sound level the
    /// user chose.
    public mutating func setSong(_ new: Song) {
        if song == nil { clipSound = Self.clipSoundWithMusic }
        song = new
        bpm = nil
        songOffset = 0
        clipsStart = 0
        endPadding = 0
    }

    /// No music: clips back at full sound and starting at the beginning.
    public mutating func removeSong() {
        song = nil
        bpm = nil
        songOffset = 0
        clipsStart = 0
        endPadding = 0
        clipSound = .full
        musicSound = .full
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
