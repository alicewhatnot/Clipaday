import AVFoundation
import ClipCore
import SwiftUI

/// Plays an export's clips in turn, as close to the finished video as possible: each from
/// the middle of the clip for the chosen length, holding its last frame if it's shorter.
/// The next clip is made ready while the current one plays.
@Observable final class PreviewPlayback {
    struct Shown {
        let item: ExportItem
        /// The frame the clip starts on, shown until its video is ready, and under it as
        /// the blurred background in Fit. Nil while loading.
        let poster: UIImage?
        let player: AVPlayer?
    }

    private(set) var shown: Shown?

    /// Runs until the calling task is cancelled (`.task(id:)` does this when the range or
    /// length changes, or the screen closes). With `isAnimated` false (Reduce Motion), it
    /// stops on the first clip.
    /// `clipSound` is the export's level for clips' own sound, times each clip's.
    func run(_ items: [ExportItem], clipLength: Double, isAnimated: Bool, clipSound: SoundLevel = .full) async {
        defer { shown?.player?.pause() }
        guard let first = items.first else {
            shown = nil
            return
        }
        // While loading: the first frame of the first clip.
        if shown?.item.mediaPath != first.mediaPath {
            shown = Shown(item: first, poster: await Self.firstFrame(of: first), player: nil)
        }

        AudioSessionService.useForAutoplay()
        var index = 0
        var ready = await Self.prepare(first, clipLength: clipLength, clipSound: clipSound)
        while !Task.isCancelled {
            show(ready)
            guard isAnimated else { return }
            let upcoming = (index + 1) % items.count
            async let next = Self.prepare(items[upcoming], clipLength: clipLength, clipSound: clipSound)
            try? await Task.sleep(for: .seconds(clipLength))
            ready = await next
            index = upcoming
        }
    }

    private func show(_ next: Shown) {
        shown?.player?.pause()
        shown = next
        next.player?.play()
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
        let window = ExportTiming.window(clipLength: clipLength, sourceDuration: duration)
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
/// clip's rotation, with the date on top. Mirrors the renderer: Fill crops; Fit shows the
/// whole picture over a blurred, darkened copy.
struct ExportPreview: View {
    let playback: PreviewPlayback
    let isEmpty: Bool
    let ratio: ExportRatio
    let framing: Framing
    let timestampPosition: TimestampSettings.Position
    /// The date for a day, from the current timestamp settings, so changing them doesn't
    /// restart playback.
    let caption: (DayKey) -> Caption?

    var body: some View {
        Color.black
            .aspectRatio(CGFloat(ratio.widthUnits) / CGFloat(ratio.heightUnits), contentMode: .fit)
            .frame(maxHeight: 220)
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
            Text("No clips in this range").font(.footnote).foregroundStyle(.white.opacity(0.7))
        } else if let shown = playback.shown {
            GeometryReader { geometry in
                ZStack {
                    QuarterTurned(quarterTurns: shown.item.quarterTurns) {
                        GeometryReader { inner in
                            clip(shown, in: inner.size, outputWidth: geometry.size.width)
                        }
                    }
                    if let caption = caption(shown.item.day) {
                        TimestampOverlay(caption: caption, position: timestampPosition)
                    }
                }
            }
        } else {
            ProgressView().tint(.white)
        }
    }

    private func clip(_ shown: Shown, in box: CGSize, outputWidth: CGFloat) -> some View {
        ZStack {
            if let poster = shown.poster {
                let source = poster.size
                let fill = max(box.width / source.width, box.height / source.height)
                let fit = min(box.width / source.width, box.height / source.height)
                // The renderer blurs by 40 pixels at its own width; scaled to this card.
                let blur = 40 * outputWidth / CGFloat(ratio.renderSize.width)
                Image(uiImage: poster)
                    .resizable()
                    .frame(width: source.width * fill, height: source.height * fill)
                    .blur(radius: framing == .fit ? blur : 0)
                    // The renderer's -0.6 EV, as a multiply.
                    .colorMultiply(framing == .fit ? Color(white: 0.66) : .white)
                if framing == .fit {
                    Image(uiImage: poster)
                        .resizable()
                        .frame(width: source.width * fit, height: source.height * fit)
                }
            }
            if let player = shown.player {
                PlayerLayerView(player: player, gravity: framing == .fit ? .resizeAspect : .resizeAspectFill)
            }
        }
        .frame(width: box.width, height: box.height)
        .clipped()
    }

    private typealias Shown = PreviewPlayback.Shown
}

/// An `AVPlayerLayer` with a clear background, so in Fit the blurred poster shows around
/// the video, and the poster shows through until the first frame is ready.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let gravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = gravity
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        // Safe: layerClass guarantees the backing layer's type.
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
