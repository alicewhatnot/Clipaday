import Foundation

/// Where every cut in an export falls.
///
/// Each cut is worked out from the start, as `clipsStart + index × clipLength`, and only
/// then rounded to a video frame. Adding up rounded segment lengths would drift: at 127.5
/// BPM one beat is 14.1 frames, and 365 of them rounded to 14 would end 1.2 s early.
public struct ClipTimeline: Hashable, Sendable {
    /// When the first clip starts, in seconds from the start of the video. Black before it.
    public var clipsStart: Double
    /// The exact length of every clip, unrounded.
    public var clipLength: Double
    public var clipCount: Int
    public var framesPerSecond: Int

    public init(clipsStart: Double = 0, clipLength: Double, clipCount: Int, framesPerSecond: Int = ExportSettings.framesPerSecond) {
        self.clipsStart = max(0, clipsStart)
        self.clipLength = clipLength
        self.clipCount = max(0, clipCount)
        self.framesPerSecond = framesPerSecond
    }

    /// The exact time of cut `index`: the start of clip `index`, or the end of the last
    /// clip when `index == clipCount`.
    public func cutTime(_ index: Int) -> Double {
        clipsStart + Double(index) * clipLength
    }

    /// Cut `index` rounded to a frame. At the shortest clip length (0.1 s, three frames)
    /// neighbouring cuts are always at least two frames apart.
    public func cutFrame(_ index: Int) -> Int {
        Int((cutTime(index) * Double(framesPerSecond)).rounded())
    }

    /// Black frames before the first clip.
    public var leadFrames: Int { cutFrame(0) }

    /// Frames in each clip's segment. Neighbouring clips can differ by a frame so that
    /// every cut stays on its exact time.
    public var frameCounts: [Int] {
        guard clipCount > 0 else { return [] }
        var counts: [Int] = []
        counts.reserveCapacity(clipCount)
        var previous = cutFrame(0)
        for index in 1...clipCount {
            let next = cutFrame(index)
            counts.append(next - previous)
            previous = next
        }
        return counts
    }

    /// The video's length: it ends when the last clip ends.
    public var totalFrames: Int { cutFrame(clipCount) }
    public var duration: Double { Double(totalFrames) / Double(framesPerSecond) }

    /// The frame `seconds` after the end of the last clip, placed from the exact end and only
    /// then rounded, like the cuts.
    public func frame(afterClips seconds: Double) -> Int {
        Int(((cutTime(clipCount) + max(0, seconds)) * Double(framesPerSecond)).rounded())
    }

    /// The clip showing at `time`, or nil before the clips start or after they end.
    public func clipIndex(at time: Double) -> Int? {
        guard clipCount > 0, clipLength > 0, time >= cutTime(0) else { return nil }
        let index = Int(((time - clipsStart) / clipLength).rounded(.down))
        return index < clipCount ? index : nil
    }
}
