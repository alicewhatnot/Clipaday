import AVFoundation
import ClipCore
import Observation
import UIKit

/// Plays the music screen's preview: the export's exact sound (each clip's sound at its
/// level times the clip sound, plus the song where it's placed), with the clip that's
/// showing at the playhead. Built by `SoundMix`, as the export is.
@MainActor @Observable
final class TimelinePlayer {
    private(set) var time: Double = 0
    private(set) var isPlaying = false
    private(set) var isPreparing = false
    private(set) var duration: Double = 0
    /// The picture for each clip, by index, loaded as it's needed.
    private(set) var posters: [Int: UIImage] = [:]

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var sourceDurations: [URL: Double] = [:]
    @ObservationIgnored private var loadingPosters: Set<Int> = []
    @ObservationIgnored private var buildID = 0

    init() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = time.seconds.isFinite ? time.seconds : 0
                self.isPlaying = self.player.rate > 0
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.isPlaying = false
            }
        }
    }

    func stop() {
        player.pause()
        isPlaying = false
    }

    /// Rebuilds the sound for new settings, keeping the playhead (moved by `shift` when the
    /// tracks moved together) and carrying on playing if it was.
    func load(items: [ExportItem], clipLength: Double, music: MusicSettings, shift: Double = 0) async {
        buildID += 1
        let id = buildID
        let wasPlaying = player.rate > 0
        let resumeAt = max(0, time - shift)
        isPreparing = true
        defer { if id == buildID { isPreparing = false } }

        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: clipLength, clipCount: items.count)
        let volumes = SoundLevel.exportVolumes(clips: items.map { ($0.hasAudio, $0.sound) }, clipSound: music.clipSound)
        let frameCounts = timeline.frameCounts
        let composed = ExportComposer.compose(music: music, clipLength: clipLength, items: items, day: items.first?.day ?? .today)
        var clips: [SoundMix.Clip] = composed.bookendSounds.filter { MediaStore.isOnDevice($0.url) }
        for (index, item) in items.enumerated() {
            guard let volume = volumes[index], let url = item.soundURL, MediaStore.isOnDevice(url) else { continue }
            let length = Double(frameCounts[index]) / Double(ExportSettings.framesPerSecond)
            let sourceDuration = await self.sourceDuration(of: url)
            let window = ExportTiming.window(clipLength: length, sourceDuration: sourceDuration)
            clips.append(SoundMix.Clip(
                url: url, startFrame: timeline.cutFrame(index), volume: Float(volume),
                sourceRange: (window.start, min(window.duration, length))
            ))
        }
        var placement: MusicPlacement?
        if let song = music.song, let url = try? MusicLibrary.url(for: song) {
            placement = MusicPlacement(
                url: url, offset: music.songOffset, volume: Float(music.musicSound.effective),
                fadeIn: composed.musicFadeIn, fadeOut: composed.musicFadeOut
            )
        }
        let totalFrames = composed.totalFrames
        let total = CMTime(value: CMTimeValue(totalFrames), timescale: CMTimeScale(ExportSettings.framesPerSecond))
        guard let (composition, mix) = try? await SoundMix.build(clips: clips, music: placement, duration: total),
              id == buildID else { return }

        let item = AVPlayerItem(asset: composition)
        item.audioMix = mix
        // Silence still has to run for the whole video, even with no sound at all.
        item.forwardPlaybackEndTime = total
        player.replaceCurrentItem(with: item)
        duration = Double(totalFrames) / Double(ExportSettings.framesPerSecond)
        await player.seek(to: CMTime(seconds: min(resumeAt, duration), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        time = min(resumeAt, duration)
        if wasPlaying { player.play() }
    }

    func play() {
        AudioSessionService.useForPlayback()
        if time >= duration - 0.05 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to target: Double) {
        let clamped = min(max(0, target), duration)
        time = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Loads the picture for clip `index` the first time it's shown.
    func poster(for index: Int, in items: [ExportItem]) -> UIImage? {
        if let image = posters[index] { return image }
        guard items.indices.contains(index), !loadingPosters.contains(index) else { return nil }
        loadingPosters.insert(index)
        let item = items[index]
        Task {
            let image: UIImage? = switch item.kind {
            case .video: await ThumbnailService.thumbnail(forVideoAt: item.mediaURL, maxPixelSize: 900)
            case .photo, .livePhoto: await Self.still(item.mediaURL)
            }
            if let image { posters[index] = image }
        }
        return nil
    }

    @concurrent
    private static func still(_ url: URL) async -> UIImage? {
        ThumbnailService.thumbnail(forImageAt: url, maxPixelSize: 900)
    }

    private func sourceDuration(of url: URL) async -> Double {
        if let known = sourceDurations[url] { return known }
        let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        sourceDurations[url] = duration
        return duration
    }
}
