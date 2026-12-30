import AVFoundation
import MainFrame
import SwiftUI

/// What the preview plays around Days: the Opening and Ending (or black where there are
/// none), from the same plans the export renders, and when each clip starts.
struct PreviewBookends: Sendable {
    var opening: BookendPlan?
    var ending: BookendPlan?
    /// When each clip starts, in seconds, then when the last one ends.
    var cuts: [Double] = []
    /// The whole video, to the End line.
    var total: Double = 0
    /// Volumes for custom Opening and Ending clips with sound, by side.
    var volumes: [BookendSide: Double] = [:]

    init() {}

    init(_ composed: ExportComposer.Result, timeline: ClipTimeline, volumes: [BookendSide: Double]) {
        let fps = Double(ExportSettings.framesPerSecond)
        opening = composed.opening
        ending = composed.ending
        cuts = (0...timeline.clipCount).map { Double(timeline.cutFrame($0)) / fps }
        total = Double(composed.totalFrames) / fps
        self.volumes = volumes
    }
}

/// Plays an export in turn, as close to the finished video as possible: the Opening, each
/// day's clip from its middle for the chosen length (holding its last frame if it's
/// shorter), the Ending, then black to the End line, with the song where it's placed. The
/// next clip is made ready while the current one plays.
@Observable final class PreviewPlayback {
    struct Shown {
        let item: ExportItem
        /// The frame the clip starts on, shown until its video is ready, and under it as
        /// the blurred background in Fit. Nil while loading.
        let poster: UIImage?
        let player: AVPlayer?
    }

    /// An Opening, Ending or black stretch on screen.
    struct Card {
        let side: BookendSide?
        let image: UIImage?
        let player: AVPlayer?
        let quarterTurns: Int
        let text: String?
        var font: TextFont = .system
        let length: Double
        let fade: Double
        let startedAt: Date

        /// How black it is `elapsed` seconds in: fading up from black for an Opening, down
        /// to it for an Ending.
        func blackness(at elapsed: Double) -> Double {
            guard fade > 0, let side else { return 0 }
            switch side {
            case .opening: return max(0, 1 - elapsed / fade)
            case .ending: return min(1, max(0, (elapsed - (length - fade)) / fade))
            }
        }
    }

    private(set) var shown: Shown?
    private(set) var card: Card?
    /// Silences the preview: the clips and the song. Muted to start with, so opening
    /// Export never plays sound by surprise.
    var isMuted = true {
        didSet { applyMute() }
    }

    @ObservationIgnored private var musicPlayer: AVPlayer?
    @ObservationIgnored private var loopStart = Date.now

    /// Runs until the calling task is cancelled (`.task(id:)` does this when anything it
    /// plays changes, or the screen closes). With `isAnimated` false (Reduce Motion), it
    /// stops on the first clip. `clipSound` is the export's level for clips' own sound,
    /// times each clip's. With a song, the song keeps time: each clip and card starts as
    /// the song reaches it, so the picture never drifts from the music.
    func run(_ items: [ExportItem], clipLength: Double, isAnimated: Bool, clipSound: SoundLevel = .full, bookends: PreviewBookends = PreviewBookends(), music: MusicPlacement? = nil) async {
        defer {
            shown?.player?.pause()
            card?.player?.pause()
            musicPlayer?.pause()
            musicPlayer = nil
        }
        guard let first = items.first, bookends.cuts.count == items.count + 1 else {
            shown = nil
            card = nil
            return
        }
        // While loading: the first frame of the first clip.
        if shown?.item.mediaPath != first.mediaPath {
            shown = Shown(item: first, poster: await Self.firstFrame(of: first), player: nil)
        }
        // With a song, it plays as the Timeline does, through the silent switch, so the
        // music is heard; without one, clips' sound mixes in quietly and follows it.
        if !isMuted {
            if music != nil { AudioSessionService.useForPlayback() } else { AudioSessionService.useForAutoplay() }
        }
        guard isAnimated else {
            card = nil
            show(await Self.prepare(first, clipLength: clipLength, clipSound: clipSound))
            return
        }
        musicPlayer = await Self.songPlayer(music, total: bookends.total)
        guard !Task.isCancelled else { return }
        applyMute()

        while !Task.isCancelled {
            // The first clip gets ready while the Opening plays.
            let firstClip = Task { await Self.prepare(first, clipLength: clipLength, clipSound: clipSound) }
            await startLoop()
            if let opening = bookends.opening {
                // A shortened Opening has black before it.
                if opening.startFrame > 0 {
                    await playBlack(until: Double(opening.startFrame) / Double(ExportSettings.framesPerSecond))
                }
                await play(opening, volume: bookends.volumes[.opening] ?? 0, until: bookends.cuts[0])
            } else if bookends.cuts[0] > 0 {
                await playBlack(until: bookends.cuts[0])
            }
            var ready = await firstClip.value
            for index in items.indices {
                guard !Task.isCancelled else { return }
                clearCard()
                show(ready)
                let upcoming = index + 1 < items.count ? index + 1 : 0
                let next = Task { await Self.prepare(items[upcoming], clipLength: clipLength, clipSound: clipSound) }
                await wait(until: bookends.cuts[index + 1])
                ready = await next.value
            }
            guard !Task.isCancelled else { return }
            if let ending = bookends.ending {
                await play(ending, volume: bookends.volumes[.ending] ?? 0, until: bookends.cuts[items.count] + Double(ending.frames) / Double(ExportSettings.framesPerSecond))
            }
            if bookends.total > now() + 0.02 {
                await playBlack(until: bookends.total)
            }
        }
    }

    // MARK: - Keeping time

    /// Seconds into the video: the song's position when there is one, otherwise the time
    /// since the loop began.
    private func now() -> Double {
        if let musicPlayer, musicPlayer.currentItem?.status != .failed {
            let time = musicPlayer.currentTime().seconds
            return time.isFinite ? time : 0
        }
        return Date.now.timeIntervalSince(loopStart)
    }

    private func wait(until time: Double) async {
        while !Task.isCancelled, now() < time - 0.005 {
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    private func startLoop() async {
        loopStart = .now
        guard let musicPlayer else { return }
        await musicPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        musicPlayer.play()
    }

    /// The song alone, placed, faded and at its level as in the export. The clips play
    /// their own sound.
    private static func songPlayer(_ music: MusicPlacement?, total: Double) async -> AVPlayer? {
        guard let music, total > 0 else { return nil }
        let end = CMTime(seconds: total, preferredTimescale: 600)
        guard let (composition, mix) = try? await SoundMix.build(clips: [], music: music, duration: end) else { return nil }
        let item = AVPlayerItem(asset: composition)
        item.audioMix = mix
        // Silence still runs to the End line, so the clock keeps going after the song.
        item.forwardPlaybackEndTime = end
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        return player
    }

    private func applyMute() {
        musicPlayer?.isMuted = isMuted
        for player in [shown?.player, card?.player].compactMap(\.self) {
            player.isMuted = isMuted || player.volume == 0
        }
    }

    private func show(_ next: Shown) {
        shown?.player?.pause()
        shown = next
        applyMute()
        next.player?.play()
    }

    private func clearCard() {
        card?.player?.pause()
        card = nil
    }

    private func play(_ plan: BookendPlan, volume: Double, until end: Double) async {
        let fps = Double(ExportSettings.framesPerSecond)
        let length = Double(plan.frames) / fps
        var image: UIImage?
        var player: AVPlayer?
        var turns = 0
        switch plan.background {
        case .black:
            break
        case .freezeFrame(let item, _, _):
            image = await BookendStills.load(plan.background)
            turns = item.quarterTurns
        case .media(let item):
            turns = item.quarterTurns
            image = await BookendStills.load(plan.background)
            if image == nil {
                // Unreadable: the export uses the freeze frame, so the preview does too.
                image = await BookendStills.load(plan.fallback)
                if case .freezeFrame(let fallbackItem, _, _) = plan.fallback { turns = fallbackItem.quarterTurns }
            } else if let movie = item.kind == .video ? item.mediaURL : (item.kind == .livePhoto ? item.pairedVideoURL : nil) {
                let moviePlayer = AVPlayer(url: movie)
                moviePlayer.volume = Float(volume)
                moviePlayer.isMuted = volume == 0
                // Holds the last frame if it's shorter than the Opening or Ending.
                moviePlayer.actionAtItemEnd = .pause
                player = moviePlayer
            }
        }
        guard !Task.isCancelled else { return }
        shown?.player?.pause()
        card?.player?.pause()
        // Dated from where the song is, so the fade lines up with it.
        let startedAt = Date.now.addingTimeInterval(-(now() - (end - length)))
        card = Card(side: plan.side, image: image, player: player, quarterTurns: turns, text: plan.text, font: plan.font, length: length, fade: Double(plan.fadeFrames) / fps, startedAt: startedAt)
        applyMute()
        player?.play()
        await wait(until: end)
    }

    private func playBlack(until end: Double) async {
        shown?.player?.pause()
        card?.player?.pause()
        card = Card(side: nil, image: nil, player: nil, quarterTurns: 0, text: nil, length: end - now(), fade: 0, startedAt: .now)
        await wait(until: end)
    }

    /// Downloads if needed, then makes a player sitting at the start of the clip's middle
    /// stretch, with that frame as the poster. Stills just get their picture.
    private static func prepare(_ item: ExportItem, clipLength: Double, clipSound: SoundLevel) async -> Shown {
        let movieURL: URL? = switch item.kind {
        case .video: item.mediaURL
        case .livePhoto: item.pairedVideoURL
        case .photo: nil
        }
        guard let movieURL else {
            await MediaStore.download([item.mediaURL])
            return Shown(item: item, poster: await still(item.mediaURL), player: nil)
        }
        await MediaStore.download([movieURL])

        let asset = AVURLAsset(url: movieURL)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let window = ExportTiming.window(clipLength: clipLength, sourceDuration: duration, chosenStart: item.momentStart)
        let start = CMTime(seconds: window.start, preferredTimescale: 600)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let poster = (try? await generator.image(at: start).image).map(UIImage.init(cgImage:))

        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        // At the level the export will use.
        let volume = item.hasAudio ? SoundLevel.mixed(clip: item.sound, clipSound: clipSound) : 0
        player.volume = Float(volume)
        player.isMuted = volume == 0
        // Holds the last frame when the clip is shorter than the chosen length, as the
        // export does.
        player.actionAtItemEnd = .pause
        await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        return Shown(item: item, poster: poster, player: player)
    }

    private static func firstFrame(of item: ExportItem) async -> UIImage? {
        switch item.kind {
        case .video: await ThumbnailService.thumbnail(forVideoAt: item.mediaURL, maxPixelSize: 800)
        case .photo, .livePhoto: await still(item.mediaURL)
        }
    }

    /// Off the main thread: decoding a full-size photo would stutter the form.
    @concurrent
    private static func still(_ url: URL) async -> UIImage? {
        ThumbnailService.thumbnail(forImageAt: url, maxPixelSize: 800)
    }
}

/// The preview card: the playing clip in the chosen shape and framing, turned by the
/// clip's rotation, with the date on top; or the Opening or Ending, fading as it will.
struct ExportPreview: View {
    let playback: PreviewPlayback
    let isEmpty: Bool
    let ratio: ExportRatio
    let framing: Framing
    let timestampPosition: TimestampSettings.Position
    var timestampFont: TextFont = .system
    var maxHeight: CGFloat = 190
    /// The date for a day, from the current timestamp settings, so changing them doesn't
    /// restart playback.
    let caption: (DayKey) -> Caption?

    var body: some View {
        // Grey with nothing to show, so the empty frame stands out from the page; black
        // behind the clips, as in the video.
        (isEmpty ? Color(.systemGray5) : Color.black)
            .aspectRatio(CGFloat(ratio.widthUnits) / CGFloat(ratio.heightUnits), contentMode: .fit)
            .frame(maxHeight: maxHeight)
            .overlay { content }
            .clipped()
            .animation(.snappy, value: ratio)
            .animation(.snappy, value: framing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview in \(ratio.rawValue), \(framing == .fit ? "fit" : "fill")")
    }

    @ViewBuilder
    private var content: some View {
        if isEmpty {
            Text("No clips in this range")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(6)
        } else if let card = playback.card {
            TimelineView(.animation(paused: card.fade == 0)) { context in
                BookendCardView(
                    image: card.image, player: card.player, quarterTurns: card.quarterTurns, text: card.text, font: card.font,
                    blackness: card.blackness(at: context.date.timeIntervalSince(card.startedAt)),
                    ratio: ratio, framing: framing
                )
            }
        } else if let shown = playback.shown {
            GeometryReader { geometry in
                ZStack {
                    QuarterTurned(quarterTurns: shown.item.quarterTurns) {
                        FramedMedia(poster: shown.poster, player: shown.player, ratio: ratio, framing: framing, outputWidth: geometry.size.width)
                    }
                    if let caption = caption(shown.item.day) {
                        TimestampOverlay(caption: caption, position: timestampPosition, font: timestampFont)
                    }
                }
            }
        } else {
            ProgressView().tint(.white)
        }
    }
}
