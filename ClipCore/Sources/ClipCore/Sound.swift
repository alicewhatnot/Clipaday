import Foundation

/// A sound control's state: muted or not, and the volume it plays at when not.
///
/// `volume` is the last audible level, kept while muted so unmuting restores it.
/// Used for each clip's own sound (saved on the entry) and for the "Clip sound" level of
/// one export. Neither ever changes a file: levels are applied when playing or mixing.
public struct SoundLevel: Hashable, Codable, Sendable {
    public var isMuted: Bool
    /// 0...1. Never 0 while stored: dragging to zero mutes instead.
    public var volume: Double

    public init(isMuted: Bool = false, volume: Double = 1) {
        self.isMuted = isMuted
        self.volume = Self.clamped(volume)
        if self.volume == 0 {
            self.isMuted = true
            self.volume = 1
        }
    }

    /// Unmuted at 100%.
    public static let full = SoundLevel()

    /// The level actually heard, 0 when muted.
    public var effective: Double { isMuted ? 0 : volume }

    /// Unmuting brings back the last volume.
    public mutating func toggleMute() {
        isMuted.toggle()
    }

    /// The slider moved to `value`. Reaching zero mutes, and keeps `restoring` (the
    /// volume before the drag began) as the level to come back to when unmuted.
    public mutating func slide(to value: Double, restoring: Double) {
        let value = Self.clamped(value)
        if value < 0.005 {
            isMuted = true
            let previous = Self.clamped(restoring)
            volume = previous < 0.005 ? 1 : previous
        } else {
            isMuted = false
            volume = value
        }
    }

    /// What one clip plays at in an export: its own level times the export's clip sound.
    /// A clip muted on its day stays silent whatever the export's level.
    public static func mixed(clip: SoundLevel, clipSound: SoundLevel) -> Double {
        clip.effective * clipSound.effective
    }

    /// Each clip's volume in an export, or nil for a clip that adds no sound: a photo, a
    /// clip with no sound track, or one that would be silent anyway.
    public static func exportVolumes(clips: [(hasAudio: Bool, level: SoundLevel)], clipSound: SoundLevel) -> [Double?] {
        clips.map { clip in
            guard clip.hasAudio else { return nil }
            let volume = mixed(clip: clip.level, clipSound: clipSound)
            return volume > 0 ? volume : nil
        }
    }

    private static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, 0), 1)
    }
}

/// Which of a movie's sound tracks is its sound. iPhone videos can carry a second,
/// disabled track (spatial audio) with the same sound; mixing both would play it twice.
public enum ClipSoundTrack {
    /// The first enabled track, or the first track if none is marked enabled. Nil
    /// without any.
    public static func index(enabled: [Bool]) -> Int? {
        enabled.firstIndex(of: true) ?? (enabled.isEmpty ? nil : 0)
    }
}
