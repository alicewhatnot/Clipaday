import Foundation

/// Where Days (the daily clips), the song, the Opening, the Ending and the End line sit
/// against the finished video, in seconds.
///
/// The video runs from 0 to the End line, which is never before the end of Days; the
/// music stops there too. The song can start later (positive offset) or have its start
/// cut off (negative offset), and Days can start later. Before Days is the Opening when
/// it's on, otherwise black, and then Days or the song must start at 0:00. After Days is
/// the Ending when it's on, then black to the End line with the music carrying on.
public struct TrackLayout: Hashable, Sendable {
    public var clipsStart: Double
    public var songOffset: Double
    public var clipsDuration: Double
    /// Nil when there's no song.
    public var songDuration: Double?
    /// Time after the last clip before the End line.
    public var endPadding: Double
    public var isOpeningOn = false
    /// The Opening's own length, used when it isn't joined to 0:00.
    public var openingLength: Double = 0
    public var isOpeningJoined = true
    public var isEndingOn = false
    /// The Ending's own length, used when it isn't joined to the End line.
    public var endingLength: Double = 0
    public var isEndingJoined = true
    /// The shortest a dragged Opening or Ending can be, so it's never too thin to grab
    /// and lengthen again: a beat with a tempo, otherwise `minimumBookendSeconds`.
    public var minimumBookendLength = TrackLayout.minimumBookendSeconds
    /// With the song looping, seconds from the start of one repeat to the next (its length
    /// less the fade between repeats). Nil when it plays once.
    public var songLoopPeriod: Double?

    public init(clipsStart: Double, songOffset: Double, clipsDuration: Double, songDuration: Double?, endPadding: Double = 0) {
        self.clipsStart = max(0, clipsStart)
        self.songOffset = songOffset
        self.clipsDuration = max(0, clipsDuration)
        self.songDuration = songDuration
        self.endPadding = max(0, endPadding)
    }

    /// The shortest a dragged Opening or Ending can be without a tempo.
    public static let minimumBookendSeconds = 0.5

    public static func minimumBookendLength(bpm: Double?) -> Double {
        bpm.map { Tempo.beatLength(bpm: $0) } ?? minimumBookendSeconds
    }

    /// Shorter than this, an Opening or Ending is hidden (its settings stay).
    public static let hiddenBelow = 0.0005

    /// How long the Opening shows: from 0:00 while joined, otherwise its own length, cut
    /// short if Days have been moved into it.
    public var openingShownLength: Double {
        guard isOpeningOn else { return 0 }
        return isOpeningJoined ? clipsStart : min(max(0, openingLength), clipsStart)
    }

    /// The Opening, straight before Days, from 0:00 unless shortened (black before it).
    /// Nil when it's off, or hidden because Days start at 0:00.
    public var openingRange: ClosedRange<Double>? {
        let length = openingShownLength
        return length > Self.hiddenBelow ? (clipsStart - length)...clipsStart : nil
    }

    /// Moves the Opening's left edge. It can't pass 0:00: reaching it joins them again.
    /// Returns true when the drag tried to go past 0:00, for a haptic.
    @discardableResult
    public mutating func setOpeningEdge(_ time: Double, snap: Double = 0) -> Bool {
        let length = max(minimumBookendLength, clipsStart - time)
        if length >= clipsStart - snap {
            isOpeningJoined = true
            openingLength = clipsStart
            return time < -0.0005
        }
        isOpeningJoined = false
        openingLength = length
        return false
    }

    /// How long the Ending shows: to the End line while joined, otherwise its own length,
    /// cut short if the End line has been pushed into it.
    public var endingShownLength: Double {
        guard isEndingOn else { return 0 }
        return isEndingJoined ? endPadding : min(max(0, endingLength), endPadding)
    }

    /// The Ending, straight after Days. Nil when it's off, or hidden because the End line
    /// is at the end of Days.
    public var endingRange: ClosedRange<Double>? {
        let length = endingShownLength
        return length > Self.hiddenBelow ? clipsEnd...(clipsEnd + length) : nil
    }

    /// Moves the Ending's right edge. It can't pass the End line: reaching it joins them
    /// again. Returns true when the drag tried to go past the line, for a haptic.
    @discardableResult
    public mutating func setEndingEdge(_ time: Double, snap: Double = 0) -> Bool {
        let length = max(minimumBookendLength, time - clipsEnd)
        if length >= endPadding - snap {
            isEndingJoined = true
            endingLength = endPadding
            return time - clipsEnd > endPadding + 0.0005
        }
        isEndingJoined = false
        endingLength = length
        return false
    }

    /// Where Days snap to while being dragged to `start`, if anywhere:
    /// - 0:00, within `zeroTolerance`, when the Opening is on (it hides there);
    /// - a strong hit in the song (`waveform`), within `tolerance`;
    /// - with a tempo, a beat of the song as it's placed, within `tolerance`.
    /// The tolerance shrinks as the user zooms in, so any hundredth can still be reached.
    /// With `loopPeriod`, the song repeats every that many seconds, and hits and beats are
    /// found in the repeat playing at `start`.
    public static func daysSnap(
        _ start: Double, songOffset: Double, bpm: Double?, waveform: Waveform?,
        isOpeningOn: Bool, tolerance: Double, zeroTolerance: Double, loopPeriod: Double? = nil
    ) -> Double? {
        if isOpeningOn, start <= zeroTolerance { return 0 }
        // The start of the repeat playing at `start`, in video time.
        var copyStart = songOffset
        if let loopPeriod, start - songOffset >= loopPeriod {
            copyStart += ((start - songOffset) / loopPeriod).rounded(.down) * loopPeriod
        }
        if let waveform, let peak = waveform.strongPeak(near: start - copyStart, tolerance: tolerance),
           peak + copyStart >= 0 {
            return peak + copyStart
        }
        if let bpm, let beat = beatSnapped(start - copyStart, bpm: bpm, tolerance: tolerance),
           beat + copyStart >= 0 {
            return beat + copyStart
        }
        return nil
    }

    /// The nearest whole number of beats from 0:00 to `time`, if it's within `tolerance`.
    public static func beatSnapped(_ time: Double, bpm: Double?, tolerance: Double) -> Double? {
        guard let bpm, tolerance > 0 else { return nil }
        let beat = Tempo.beatLength(bpm: bpm)
        let nearest = (time / beat).rounded() * beat
        return abs(nearest - time) <= tolerance ? nearest : nil
    }

    public init(music: MusicSettings, clipLength: Double, clipCount: Int) {
        self.init(
            clipsStart: music.clipsStart,
            songOffset: music.songOffset,
            clipsDuration: clipLength * Double(clipCount),
            songDuration: music.song?.duration,
            endPadding: music.endPadding
        )
        isOpeningOn = music.opening.isOn
        isEndingOn = music.ending.isOn
        openingLength = music.openingLength
        isOpeningJoined = music.isOpeningJoined
        minimumBookendLength = Self.minimumBookendLength(bpm: music.effectiveBPM)
        endingLength = music.endingLength
        isEndingJoined = music.isEndingJoined
        if music.loopsSong(forVideoEnd: videoDuration), let duration = music.song?.duration {
            songLoopPeriod = max(0.1, duration - music.loopFadeSeconds)
        }
    }

    /// Whether the song needs looping, from where one play of it ends.
    public enum LoopNeed: Sendable {
        /// It reaches the End line: looping would change nothing, so it's greyed out.
        case notNeeded
        /// It covers the Opening, Days and Ending but stops before the End line, in the
        /// black after them. Looping is offered, without a warning.
        case optional
        /// It stops before the content ends: a note suggests looping.
        case needed
    }

    /// The end of what's shown: the Ending's end, or the end of Days without one.
    public var contentEnd: Double { endingRange?.upperBound ?? clipsEnd }

    /// Where one play of the song ends, looping or not. Nil without a song.
    public var songSinglePlayEnd: Double? { songDuration.map { songOffset + $0 } }

    /// Nil without a song.
    public var loopNeed: LoopNeed? {
        guard let end = songSinglePlayEnd else { return nil }
        if end >= videoDuration - 0.0005 { return .notNeeded }
        if end >= contentEnd - 0.0005 { return .optional }
        return .needed
    }

    /// Where the song stops before the content ends, when it's worth a note: it needs
    /// looping and looping is off. Nil otherwise.
    public var musicEndsBeforeContent: Double? {
        guard loopNeed == .needed, songLoopPeriod == nil, let end = songSinglePlayEnd else { return nil }
        return max(0, end)
    }

    /// Where the song's sound ends, in video time: its own end, or with looping, the End
    /// line (or its first play's end, if that's later). Nil without a song.
    public var songEnd: Double? {
        guard let songDuration else { return nil }
        let end = songOffset + songDuration
        return songLoopPeriod == nil ? end : max(end, videoDuration)
    }

    /// The moment of the song playing at `videoTime`, in the newest repeat when it loops.
    public func songTime(at videoTime: Double) -> Double {
        let time = videoTime - songOffset
        guard let period = songLoopPeriod, time >= period else { return time }
        return time - (time / period).rounded(.down) * period
    }

    /// When the last clip ends.
    public var clipsEnd: Double { clipsStart + clipsDuration }

    /// The video's end: the last clip's end, or later if the user moved it.
    public var videoDuration: Double { clipsEnd + endPadding }

    /// Everything there is to show: from the song's start (before 0:00 when it's cut off)
    /// to whichever ends last, the video or the song.
    public var projectRange: ClosedRange<Double> {
        let lower = min(0, songOffset)
        let upper = max(videoDuration, songEnd ?? 0)
        return lower...max(upper, lower + 0.001)
    }

    /// Moves the video's end, never before the last clip ends. Within `snap` seconds of
    /// it, it lands exactly on it.
    public mutating func setEnd(_ time: Double, snap: Double = 0) {
        let padding = min(time, maxVideoDuration) - clipsEnd
        endPadding = padding <= snap ? 0 : padding
    }

    /// How far past the last thing in the video the End line can go.
    public static let endReach = 10.0

    /// The furthest the End line can go: `endReach` after whatever finishes last, Days, a
    /// shortened Ending or the song. (A joined Ending ends at the line, so it doesn't count.)
    public var maxVideoDuration: Double {
        var last = clipsEnd
        if isEndingOn, !isEndingJoined { last = max(last, clipsEnd + endingLength) }
        // A looping song counts once, so turning looping on never pulls the End line back.
        if let songDuration { last = max(last, songOffset + songDuration) }
        return last + Self.endReach
    }

    /// Pulls the End line back within reach, after something it was measured from moved.
    public mutating func clampEnd() {
        endPadding = max(0, min(endPadding, maxVideoDuration - clipsEnd))
    }

    /// When the music is heard, in video time, or nil with no song or none of it inside
    /// the video.
    public var musicRange: ClosedRange<Double>? {
        guard let songEnd else { return nil }
        let start = max(0, songOffset)
        let end = min(videoDuration, songEnd)
        return end > start ? start...end : nil
    }

    /// Seconds cut off the song's start, kept faintly visible and never removed from the file.
    public var trimmedSongStart: Double { max(0, -songOffset) }

    /// When the song runs out, in video time, if that's before the video ends.
    public var musicEndsEarly: Double? {
        guard let end = songEnd else { return nil }
        return end < videoDuration ? max(0, end) : nil
    }

    /// The parts of the video with no music: before a late-starting song, and after a
    /// song that ends early. Empty when there's no song at all.
    public var silentRanges: [ClosedRange<Double>] {
        guard songDuration != nil else { return [] }
        guard let music = musicRange else { return [0...videoDuration] }
        var ranges: [ClosedRange<Double>] = []
        if music.lowerBound > 0 { ranges.append(0...music.lowerBound) }
        if music.upperBound < videoDuration { ranges.append(music.upperBound...videoDuration) }
        return ranges
    }

    /// Closes any gap before both tracks by moving them back together, keeping them lined
    /// up with each other. Returns how far they moved, so a playhead can follow.
    /// With the Opening on, nothing moves: it fills the space.
    @discardableResult
    public mutating func closeGap() -> Double {
        guard !isOpeningOn else { return 0 }
        guard songDuration != nil else {
            let shift = clipsStart
            clipsStart = 0
            return shift
        }
        let shift = min(clipsStart, songOffset)
        guard shift > 0 else { return 0 }
        clipsStart -= shift
        songOffset -= shift
        return shift
    }

    /// Moves the clips against the music by `delta` seconds. Clips can't start before
    /// 0:00, so moving them earlier from there moves the song later instead, which lines
    /// them up the same way.
    public mutating func nudgeClips(by delta: Double) {
        let target = clipsStart + delta
        if target >= 0 || songDuration == nil {
            clipsStart = max(0, target)
        } else {
            clipsStart = 0
            songOffset -= target
        }
        closeGap()
    }

    /// Drags keep the song from leaving the video entirely, so it can always be dragged back.
    public mutating func setSongOffset(_ offset: Double, minimumOverlap: Double = 0.5) {
        guard let songDuration else { return }
        let lowest = -(songDuration - minimumOverlap)
        let highest = max(0, videoDuration - minimumOverlap)
        songOffset = min(max(offset, lowest), highest)
    }

    public func apply(to music: inout MusicSettings) {
        music.clipsStart = clipsStart
        music.songOffset = songOffset
        music.endPadding = endPadding
        music.endingLength = endingLength
        music.isEndingJoined = isEndingJoined
        music.openingLength = openingLength
        music.isOpeningJoined = isOpeningJoined
    }
}

/// The part of the timeline on screen: where it starts and how much it shows.
public struct TimelineViewport: Hashable, Sendable {
    public private(set) var start: Double
    public private(set) var visibleDuration: Double
    public private(set) var total: Double
    /// How far left of 0:00 it can scroll: the cut-off start of a song, shown faintly.
    /// `total` is likewise the right end of the project, past the video's end if the song
    /// runs on.
    public private(set) var lowerBound: Double = 0

    /// The closest zoom: a second and a half across the screen, enough to place a cut to
    /// a hundredth of a second.
    public static let minimumVisible = 1.5

    public init(total: Double) {
        self.total = max(total, Self.minimumVisible)
        start = 0
        visibleDuration = self.total
    }

    public var end: Double { start + visibleDuration }

    /// The video changed length: stays where it was where possible. `lowerBound` is 0
    /// or the (negative) time the song's cut-off start reaches back to.
    public mutating func setTotal(_ newTotal: Double, lowerBound newLower: Double = 0) {
        let wasFitted = start <= lowerBound + 0.0001 && visibleDuration >= span - 0.0001
        total = max(newTotal, Self.minimumVisible)
        lowerBound = min(0, newLower)
        if wasFitted { fit() } else { clamp() }
    }

    public var span: Double { total - lowerBound }

    /// Everything on screen: the whole project, including a song's cut-off start.
    public mutating func fit() {
        start = lowerBound
        visibleDuration = span
    }

    /// The share of the width the opening view gives Days at least.
    public static let openingDaysFraction = 0.3

    /// The opening view: `range` (Days) centred, filling at least `fraction` of the width.
    /// When fitting everything already gives it that much, that's the view. Only the view
    /// changes, never a time.
    public mutating func frame(_ range: ClosedRange<Double>, fraction: Double = openingDaysFraction) {
        fit()
        let length = range.upperBound - range.lowerBound
        guard length > 0, length / span < fraction else { return }
        visibleDuration = min(max(length / fraction, Self.minimumVisible), span)
        start = (range.lowerBound + range.upperBound) / 2 - visibleDuration / 2
        clamp()
    }

    /// How far the view may run past either end of the project when zoomed in: up to half
    /// the screen, so anything (Days at 0:00, say) can be centred, with empty space beside
    /// it. None when everything is shown.
    public var overscroll: Double { max(0, min(visibleDuration / 2, span - visibleDuration)) }

    /// Scales the view by `factor` (above 1 zooms in), keeping `anchor` (a time) where it is.
    public mutating func zoom(by factor: Double, around anchor: Double) {
        guard factor > 0 else { return }
        let fraction = visibleDuration > 0 ? (anchor - start) / visibleDuration : 0.5
        visibleDuration = min(max(visibleDuration / factor, Self.minimumVisible), span)
        start = anchor - fraction * visibleDuration
        clamp()
    }

    /// Shows `duration` seconds centred on `time`.
    public mutating func show(_ time: Double, visible duration: Double) {
        visibleDuration = min(max(duration, Self.minimumVisible), span)
        start = time - visibleDuration / 2
        clamp()
    }

    public mutating func scroll(toStart newStart: Double) {
        start = newStart
        clamp()
    }

    /// Centres `time` without zooming, as tapping the overview does.
    public mutating func centre(on time: Double) {
        scroll(toStart: time - visibleDuration / 2)
    }

    public func contains(_ time: Double) -> Bool { time >= start && time <= end }

    /// The highlighted part of the overview, as fractions of its width. Never narrower
    /// than `minimumWidth`, so it can always be dragged.
    /// Measured across the whole project, as the overview shows it.
    /// The part of the project on screen (empty space past its ends isn't on the bar).
    public func highlight(minimumWidth: Double) -> (start: Double, width: Double) {
        let lower = (max(start, lowerBound) - lowerBound) / span
        let upper = (min(end, total) - lowerBound) / span
        let width = min(1, max(upper - lower, min(minimumWidth, 1)))
        let centre = (lower + upper) / 2
        let left = min(max(centre - width / 2, 0), 1 - width)
        return (left, width)
    }

    private mutating func clamp() {
        visibleDuration = min(max(visibleDuration, Self.minimumVisible), span)
        start = min(max(start, lowerBound - overscroll), total - visibleDuration + overscroll)
    }
}

/// The ruler's tick spacing and labels for a zoom level.
public enum RulerScale {
    private static let steps: [Double] = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1200]

    /// The labelled step, chosen so labels sit at least `minimumSpacing` points apart.
    public static func step(visibleDuration: Double, width: Double, minimumSpacing: Double = 64) -> Double {
        guard width > 0, visibleDuration > 0 else { return 1 }
        let pointsPerSecond = width / visibleDuration
        return steps.first { $0 * pointsPerSecond >= minimumSpacing } ?? steps.last!
    }

    /// "1:05" for whole seconds, "0:01.5" or "0:01.25" for finer steps.
    public static func label(_ time: Double, step: Double) -> String {
        let digits = step >= 1 ? 0 : (step >= 0.1 ? 1 : 2)
        let scale = pow(10, Double(digits))
        let rounded = (time * scale).rounded() / scale
        let minutes = Int(rounded) / 60
        let seconds = rounded - Double(minutes * 60)
        let secondsText = String(format: digits == 0 ? "%02.0f" : "%0\(3 + digits).\(digits)f", seconds)
        return "\(minutes):\(secondsText)"
    }
}

/// A song's loudness over time, for drawing and for snapping to beats.
public struct Waveform: Hashable, Codable, Sendable {
    /// The loudest sample in each bucket, 0...1.
    public let peaks: [Float]
    public let bucketsPerSecond: Double

    public init(peaks: [Float], bucketsPerSecond: Double) {
        self.peaks = peaks
        self.bucketsPerSecond = bucketsPerSecond
    }

    public var duration: Double { Double(peaks.count) / bucketsPerSecond }

    /// The loudest bucket in a stretch of the song, for drawing at any zoom.
    public func peak(from start: Double, to end: Double) -> Float {
        let first = max(0, Int(start * bucketsPerSecond))
        let last = min(peaks.count, Int((end * bucketsPerSecond).rounded(.up)))
        guard first < last else { return first < peaks.count ? peaks[first] : 0 }
        return peaks[first..<last].max() ?? 0
    }

    /// A strong hit (a drum, a downbeat) within `tolerance` seconds of `time` in the song,
    /// if there is one: a local peak at least `strength` of the song's loudest and well
    /// above what comes just before it. Nil means stay where the user put it.
    public func strongPeak(near time: Double, tolerance: Double = 0.06, strength: Float = 0.6) -> Double? {
        guard let loudest = peaks.max(), loudest > 0 else { return nil }
        let lower = max(1, Int(((time - tolerance) * bucketsPerSecond).rounded(.down)))
        let upper = min(peaks.count - 2, Int(((time + tolerance) * bucketsPerSecond).rounded(.up)))
        guard lower <= upper else { return nil }
        var best: (index: Int, value: Float)?
        let lookBack = max(2, Int(0.05 * bucketsPerSecond))
        for index in lower...upper {
            let value = peaks[index]
            guard value >= loudest * strength, value >= peaks[index - 1], value >= peaks[index + 1] else { continue }
            // An onset: clearly louder than the moment before it.
            let before = peaks[max(0, index - lookBack)..<index]
            let quiet = before.reduce(0, +) / Float(max(1, before.count))
            guard value > quiet * 1.5 else { continue }
            if best == nil || abs(Double(index) / bucketsPerSecond - time) < abs(Double(best!.index) / bucketsPerSecond - time) {
                best = (index, value)
            }
        }
        // The start of the hit's bucket, where the sound begins.
        return best.map { Double($0.index) / bucketsPerSecond }
    }
}
