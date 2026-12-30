import AVFoundation
import MainFrame
import CoreImage
import SwiftUI

/// A picture or playing clip in the export's shape and framing, as the renderer draws it:
/// Fill crops; Fit shows the whole picture over a blurred, darkened copy.
struct FramedMedia: View {
    let poster: UIImage?
    let player: AVPlayer?
    let ratio: ExportRatio
    let framing: Framing
    /// The card's width, to scale the renderer's blur.
    let outputWidth: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let box = geometry.size
            ZStack {
                if let poster {
                    let source = poster.size
                    let fill = Framing.fill.scale(source: (source.width, source.height), target: (box.width, box.height))
                    let fit = Framing.fit.scale(source: (source.width, source.height), target: (box.width, box.height))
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
                if let player {
                    // Its own layer for each clip, framed at the clip's exact placement from
                    // the poster's shape (already rotated). Left to the player layer, a new
                    // clip was drawn stretched across the frame until it worked out the
                    // clip's shape, and reusing one layer for every clip made that worse.
                    if let poster, let place = framing.placement(source: (poster.size.width, poster.size.height), target: (box.width, box.height)) {
                        PlayerLayerView(player: player, gravity: .resizeAspect)
                            .frame(width: place.width, height: place.height)
                            .id(ObjectIdentifier(player))
                    } else {
                        PlayerLayerView(player: player, gravity: framing == .fit ? .resizeAspect : .resizeAspectFill)
                            .id(ObjectIdentifier(player))
                    }
                }
            }
            .frame(width: box.width, height: box.height)
            .clipped()
        }
    }
}

/// An Opening or Ending as it looks at one moment: its background, its text, and black
/// over both by `blackness` (1 is fully black) for the fade.
struct BookendCardView: View {
    let image: UIImage?
    var player: AVPlayer?
    let quarterTurns: Int
    let text: String?
    var font: TextFont = .system
    let blackness: Double
    let ratio: ExportRatio
    let framing: Framing

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if image != nil || player != nil {
                    QuarterTurned(quarterTurns: quarterTurns) {
                        FramedMedia(poster: image, player: player, ratio: ratio, framing: framing, outputWidth: geometry.size.width)
                    }
                }
                if let text {
                    BookendTitleView(text: text, font: font)
                }
                Color.black.opacity(min(1, max(0, blackness)))
            }
        }
    }
}

/// Stills for an Opening or Ending's background, loaded off the main thread and kept, so
/// the previews show the same frame the export renders.
@MainActor @Observable
final class BookendStills {
    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    private static let context = CIContext()

    /// The still for a background, starting to load it the first time it's asked for.
    func image(for background: BookendPlan.Background) -> UIImage? {
        guard let key = Self.key(background) else { return nil }
        if let image = images[key] { return image }
        guard !loading.contains(key) else { return nil }
        loading.insert(key)
        Task {
            if let image = await Self.load(background) { images[key] = image }
            loading.remove(key)
        }
        return nil
    }

    static func key(_ background: BookendPlan.Background) -> String? {
        switch background {
        case .black: nil
        case .freezeFrame(let item, let frames, let last): "f|\(item.mediaPath)|\(frames)|\(last)"
        case .media(let item): "m|\(item.mediaPath)"
        }
    }

    @concurrent
    static func load(_ background: BookendPlan.Background) async -> UIImage? {
        let image: CIImage? = switch background {
        case .black: nil
        case .freezeFrame(let item, let frames, let last): await FreezeFrame.image(of: item, clipFrames: frames, last: last, maxPixelSize: 900)
        case .media(let item): await FreezeFrame.start(of: item, maxPixelSize: 900)
        }
        guard let image, let cgImage = context.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// An `AVPlayerLayer` with a clear background, so in Fit the blurred poster shows around
/// the video, and the poster shows through until the first frame is ready.
struct PlayerLayerView: UIViewRepresentable {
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
