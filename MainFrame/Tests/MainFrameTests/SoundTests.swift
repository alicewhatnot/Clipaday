import Foundation
import Testing
@testable import MainFrame

struct SoundLevelTests {
    @Test func defaultsToUnmutedAtFull() {
        #expect(SoundLevel().effective == 1)
        #expect(!SoundLevel().isMuted)
    }

    @Test func unmutingRestoresTheLastVolume() {
        var level = SoundLevel(volume: 0.4)
        level.toggleMute()
        #expect(level.effective == 0)
        #expect(level.volume == 0.4)
        level.toggleMute()
        #expect(level.effective == 0.4)
    }

    @Test func draggingToZeroMutesAndKeepsTheEarlierVolume() {
        var level = SoundLevel(volume: 0.7)
        level.slide(to: 0.2, restoring: 0.7)
        #expect(level.effective == 0.2)
        level.slide(to: 0, restoring: 0.7)
        #expect(level.isMuted)
        #expect(level.effective == 0)
        level.toggleMute()
        #expect(level.effective == 0.7)
        level.slide(to: 0.5, restoring: 0)
        #expect(!level.isMuted)
        #expect(level.effective == 0.5)
    }

    @Test func zeroIsNeverStoredAsAVolume() {
        let level = SoundLevel(isMuted: false, volume: 0)
        #expect(level.isMuted)
        #expect(level.volume == 1)
        var other = SoundLevel()
        other.slide(to: 0, restoring: 0)
        #expect(other.volume == 1)
    }

    @Test func survivesSavingAndLoading() throws {
        let level = SoundLevel(isMuted: true, volume: 0.35)
        let data = try JSONEncoder().encode(level)
        #expect(try JSONDecoder().decode(SoundLevel.self, from: data) == level)
    }

    @Test func exportVolumeMultipliesClipAndClipSound() {
        let clip = SoundLevel(volume: 0.5)
        #expect(SoundLevel.mixed(clip: clip, clipSound: SoundLevel(volume: 0.2)) == 0.1)
        #expect(SoundLevel.mixed(clip: clip, clipSound: .full) == 0.5)
        #expect(SoundLevel.mixed(clip: SoundLevel(isMuted: true, volume: 0.9), clipSound: .full) == 0, "muted on its day stays muted")
        #expect(SoundLevel.mixed(clip: clip, clipSound: SoundLevel(isMuted: true)) == 0)
    }
}

struct ExportSoundTests {
    @Test func mixesClipsWithAndWithoutSound() {
        let volumes = SoundLevel.exportVolumes(clips: [
            (hasAudio: true, level: .full),                       // a video with sound
            (hasAudio: false, level: .full),                      // a photo
            (hasAudio: true, level: SoundLevel(volume: 0.5)),     // turned down on its day
            (hasAudio: true, level: SoundLevel(isMuted: true)),   // muted on its day
            (hasAudio: false, level: SoundLevel(volume: 0.3)),    // recorded without a microphone
        ], clipSound: SoundLevel(volume: 0.2))
        #expect(volumes.count == 5)
        #expect(abs((volumes[0] ?? 0) - 0.2) < 1e-9)
        #expect(volumes[1] == nil)
        #expect(abs((volumes[2] ?? 0) - 0.1) < 1e-9)
        #expect(volumes[3] == nil)
        #expect(volumes[4] == nil)
    }

    @Test func mutingClipSoundSilencesEveryClip() {
        let volumes = SoundLevel.exportVolumes(clips: [(true, .full), (true, SoundLevel(volume: 0.4))], clipSound: SoundLevel(isMuted: true))
        #expect(volumes.allSatisfy { $0 == nil })
    }
}

struct ClipTimelineTests {
    @Test func evenTenthsGiveEvenSegments() {
        let timeline = ClipTimeline(clipLength: 1, clipCount: 365)
        #expect(timeline.frameCounts.allSatisfy { $0 == 30 })
        #expect(timeline.duration == 365)
        #expect(timeline.leadFrames == 0)
    }

    @Test func clipsStartingLaterHaveBlackBefore() {
        let timeline = ClipTimeline(clipsStart: 1.5, clipLength: 1, clipCount: 2)
        #expect(timeline.leadFrames == 45)
        #expect(timeline.frameCounts == [30, 30])
        #expect(timeline.duration == 3.5)
        #expect(timeline.clipIndex(at: 1) == nil)
        #expect(timeline.clipIndex(at: 2.6) == 1)
        #expect(timeline.clipIndex(at: 3.6) == nil)
    }

    @Test(arguments: [92.0, 120.0, 127.5])
    func cutsStayWithinAFrameOfTheBeatAcrossAYear(bpm: Double) {
        let beats = 2.0
        let length = beats * 60 / bpm
        let start = 0.37
        let timeline = ClipTimeline(clipsStart: start, clipLength: length, clipCount: 365)
        let fps = Double(timeline.framesPerSecond)
        var frame = timeline.leadFrames
        for (index, count) in timeline.frameCounts.enumerated() {
            let beatTime = start + Double(index) * beats * 60 / bpm
            #expect(abs(Double(frame) / fps - beatTime) <= 1 / fps)
            frame += count
        }
        let end = start + 365 * length
        #expect(abs(Double(frame) / fps - end) <= 1 / fps)
        #expect(frame == timeline.totalFrames)
    }

    @Test func shortestLengthKeepsEveryClip() {
        let timeline = ClipTimeline(clipsStart: 0.02, clipLength: ExportSettings.clipLengthRange.lowerBound, clipCount: 365)
        #expect(timeline.frameCounts.allSatisfy { $0 >= 2 })
    }
}
