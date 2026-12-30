import Foundation

/// When each play of the song is heard and how loud, for the mix. The song plays once,
/// or with looping, again and again to the End line, each repeat fading into the next
/// over `crossfade` seconds. Its level follows the song's own fades (in where it starts,
/// out where it stops) and the Opening's and Ending's, whichever is quieter.
public struct MusicSchedule: Sendable {
    /// One play of the song: which part of the file, where in the video, and which of two
    /// tracks it's on (repeats alternate when they overlap, so each can fade alone).
    public struct Segment: Hashable, Sendable {
        public let sourceStart: Double
        public let at: Double
        public let length: Double
        public let track: Int
        /// Seconds it fades up from the repeat before, and down into the one after.
        public let crossfadeIn: Double
        public let crossfadeOut: Double

        public var end: Double { at + length }
    }

    public let segments: [Segment]
    /// Where the music stops: the End line, or the song's end if it doesn't loop and ends sooner.
    public let musicEnd: Double
    public let duration: Double
    public let volume: Double
    let songFadeIn: Double
    let songFadeOut: Double
    let bookendFadeIn: Double
    let bookendFadeOut: Double

    public init(
        offset: Double, songLength: Double, loops: Bool, crossfade: Double, duration: Double,
        volume: Double = 1, songFadeIn: Double = 0, songFadeOut: Double = 0,
        bookendFadeIn: Double = 0, bookendFadeOut: Double = 0
    ) {
        self.duration = duration
        self.volume = volume
        self.songFadeIn = songFadeIn
        self.songFadeOut = songFadeOut
        self.bookendFadeIn = bookendFadeIn
        self.bookendFadeOut = bookendFadeOut
        let crossfade = loops ? min(max(0, crossfade), songLength / 2) : 0

        // A negative offset cuts off the song's start; a positive one starts it later.
        var plays: [(source: Double, at: Double, length: Double)] = []
        let sourceStart = max(0, -offset)
        var at = max(0, offset)
        var length = songLength - sourceStart
        while length > 0, at < duration {
            plays.append((plays.isEmpty ? sourceStart : 0, at, min(length, duration - at)))
            guard loops, songLength > crossfade + 0.01 else { break }
            at += length - crossfade
            length = songLength
        }
        segments = plays.enumerated().map { index, play in
            Segment(
                sourceStart: play.source, at: play.at, length: play.length,
                track: crossfade > 0 ? index % 2 : 0,
                crossfadeIn: index > 0 ? crossfade : 0,
                crossfadeOut: index < plays.count - 1 ? crossfade : 0
            )
        }
        musicEnd = min(duration, plays.last.map { $0.at + $0.length } ?? 0)
    }

    /// Where the song is first heard.
    public var musicStart: Double { segments.first?.at ?? 0 }

    /// The level of `segment` at `time`.
    public func gain(at time: Double, in segment: Segment) -> Double {
        func ramp(_ elapsed: Double, over length: Double) -> Double {
            length <= 0 ? 1 : min(1, max(0, elapsed / length))
        }
        let fadeIn = min(ramp(time - musicStart, over: songFadeIn), ramp(time, over: bookendFadeIn))
        let fadeOut = min(ramp(musicEnd - time, over: songFadeOut), ramp(duration - time, over: bookendFadeOut))
        let crossfade = min(ramp(time - segment.at, over: segment.crossfadeIn), ramp(segment.end - time, over: segment.crossfadeOut))
        return volume * fadeIn * fadeOut * crossfade
    }

    /// Times within `segment` to set its level at, so straight ramps between them follow
    /// every fade: its ends, each fade's edges, and every `step` seconds inside a fade.
    public func breakpoints(in segment: Segment, step: Double = 0.05) -> [Double] {
        let fades: [ClosedRange<Double>] = [
            musicStart...(musicStart + songFadeIn),
            0...bookendFadeIn,
            (musicEnd - songFadeOut)...musicEnd,
            (duration - bookendFadeOut)...duration,
            segment.at...(segment.at + segment.crossfadeIn),
            (segment.end - segment.crossfadeOut)...segment.end,
        ].filter { $0.upperBound - $0.lowerBound > 0.0001 }
        var times: Set<Double> = [segment.at, segment.end]
        for fade in fades {
            var time = max(fade.lowerBound, segment.at)
            let last = min(fade.upperBound, segment.end)
            guard time < last else { continue }
            while time < last {
                times.insert(time)
                time += step
            }
            times.insert(last)
        }
        return times.sorted()
    }
}
