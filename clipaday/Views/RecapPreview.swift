import ClipCore
import SwiftUI

/// A small looping flipbook of the latest clips under the calendar, like a taste of an
/// export. Always landscape, so it fits under the grid without taking over the page.
/// It shows each clip's still rather than playing them, which keeps it light.
struct RecapPreview: View {
    /// Oldest first, as `Recap.days` returns them.
    let entries: [Entry]
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.recapQuarterTurns) private var storedTurns = 0
    @State private var frames: [Frame] = []
    /// Counts up without wrapping, so the fourth tap carries on clockwise instead of
    /// spinning back three quarters. Only `storedTurns` is kept between launches.
    @State private var turns: Int?

    private static let secondsPerClip = 0.5

    var body: some View {
        Button(action: onTap) {
            RoundedRectangle(cornerRadius: 12)
                .fill(.fill.tertiary)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { content }
                // On the card, not each clip, so it stays still while the clips slide.
                .overlay(alignment: .topLeading) {
                    if !frames.isEmpty {
                        Label("Last \(entries.count) Clips", systemImage: "play.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: .capsule)
                            .environment(\.colorScheme, .dark)
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                }
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Preview of your last \(entries.count) clips")
        .accessibilityHint("Opens Export")
        // Kept outside the card's button so tapping it rotates instead of opening Export.
        .overlay(alignment: .topTrailing) {
            if !frames.isEmpty {
                Button("Rotate Preview", systemImage: "rotate.right") {
                    let next = (turns ?? storedTurns) + 1
                    withAnimation(.snappy) { turns = next }
                    storedTurns = next % 4
                }
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .padding(8)
                .background(.ultraThinMaterial, in: .circle)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .padding(8)
            }
        }
        .task(id: entries.map(\.mediaPath)) {
            frames = await Self.loadFrames(for: entries.compactMap(FrameSource.init))
        }
    }

    @ViewBuilder
    private var content: some View {
        if frames.isEmpty {
            ProgressView()
        } else if reduceMotion {
            // Reduce Motion: no flipping, just the latest clip.
            frameView(frames[frames.count - 1], index: frames.count - 1)
        } else {
            TimelineView(.periodic(from: .now, by: Self.secondsPerClip)) { context in
                // From the clock rather than a counter, so it keeps going after a redraw.
                let index = Int(context.date.timeIntervalSinceReferenceDate / Self.secondsPerClip) % frames.count
                ZStack {
                    // A new identity per clip, so each one slides in and pushes the last out.
                    frameView(frames[index], index: index)
                        .id(index)
                        .transition(.push(from: .trailing))
                }
                .animation(.easeInOut(duration: 0.3), value: index)
            }
        }
    }

    private func frameView(_ frame: Frame, index: Int) -> some View {
        GeometryReader { geometry in
            picture(frame.image, in: geometry.size)
        }
        .clipped()
        .overlay(alignment: .bottomLeading) {
            Text(frame.day.startDate(in: .current), format: .dateTime.day().month(.abbreviated))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: .capsule)
                .padding(8)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    /// The still, turned by the chosen quarter turns and still filling the card. A
    /// sideways turn lays the picture out with width and height swapped before rotating.
    /// Only the display turns; the clip's files are never changed.
    private func picture(_ image: UIImage, in size: CGSize) -> some View {
        let quarterTurns = turns ?? storedTurns
        let isSideways = quarterTurns % 2 == 1
        return Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: isSideways ? size.height : size.width, height: isSideways ? size.width : size.height)
            .clipped()
            .rotationEffect(.degrees(Double(quarterTurns) * 90))
            .frame(width: size.width, height: size.height)
    }

    // MARK: - Loading

    private struct Frame: Sendable {
        let day: DayKey
        let image: UIImage
    }

    /// What's needed to load one frame, taken from the entry on the main actor.
    private struct FrameSource: Sendable {
        let day: DayKey
        let url: URL
        let isVideo: Bool

        @MainActor
        init?(_ entry: Entry) {
            guard let day = entry.dayKey, let url = try? MediaStore.url(for: entry.mediaPath) else { return nil }
            self.day = day
            self.url = url
            self.isVideo = entry.kind == .video
        }
    }

    /// Decodes off the main thread: 30 stills at once would make the calendar stutter.
    /// Small enough that all of them together use only a few megabytes.
    @concurrent
    private static func loadFrames(for sources: [FrameSource]) async -> [Frame] {
        var frames: [Frame] = []
        for source in sources {
            let image = source.isVideo
                ? await ThumbnailService.thumbnail(forVideoAt: source.url, maxPixelSize: 640)
                : ThumbnailService.thumbnail(forImageAt: source.url, maxPixelSize: 640)
            if let image { frames.append(Frame(day: source.day, image: image)) }
        }
        return frames
    }
}
