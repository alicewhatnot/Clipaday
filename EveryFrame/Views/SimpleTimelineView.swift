import MainFrame
import SwiftUI

/// The Timeline's Simple mode: one thing to change. A fixed box, outlined in the accent,
/// is the whole video (from 0:00, where any Opening starts, to the End line), and the song
/// slides under it: whatever part of the song is inside the box is what the video plays.
/// It settles on a strong hit or a beat. Only the song moves: the Opening, Days and the End
/// line keep their places, which Advanced mode can change. Both modes edit the same
/// settings, so a change in one shows in the other.
struct SimpleTimelineView: View {
    @Binding var music: MusicSettings
    let clipLength: Double
    let clipCount: Int
    let waveform: Waveform?
    let player: TimelinePlayer
    let onOpenMusic: () -> Void
    /// The song moved: rebuilds the sound.
    let onCommit: () -> Void
    /// The song settled on a hit or beat, for a light tick.
    let onSnap: () -> Void

    @Environment(\.appTheme) private var theme
    @State private var position = ScrollPosition(edge: .leading)
    @State private var phase: ScrollPhase = .idle
    @State private var width: CGFloat = 0
    /// The song's quietest typical and loudest levels, so bars use their full range for
    /// loud and quiet songs alike. Worked out once per waveform.
    @State private var range: ClosedRange<Double> = 0...1

    /// How far the song can be dragged past the line, so it starts up to 5 s into the video.
    static let lead: Double = 5
    static let trackHeight: CGFloat = 76

    /// The box's edges: inset enough to show a little of the song either side.
    static let boxInset: CGFloat = 20
    private var boxLeft: CGFloat { Self.boxInset }
    private var boxRight: CGFloat { max(boxLeft + 1, width - Self.boxInset) }

    /// The scale that fits the whole video in the box.
    private var pointsPerSecond: Double {
        Double(boxRight - boxLeft) / max(0.5, layout.videoDuration)
    }

    private var layout: TrackLayout {
        TrackLayout(music: music, clipLength: clipLength, clipCount: clipCount)
    }

    /// The song's moment at 0:00; negative when the song starts after the video does.
    private var songTimeAtStart: Double { max(-Self.lead, -music.songOffset) }

    /// The latest moment the video can start in the song, leaving a little of it to hear.
    private var latestSongTime: Double { max(0, (music.song?.duration ?? 0) - 0.5) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if music.song == nil {
                addMusicLane
            } else {
                Canvas { context, size in draw(in: &context, size: size) }
                    .allowsHitTesting(false)
                scroller
                box
            }
        }
        .frame(height: Self.trackHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: waveform, initial: true) { range = Self.levelRange(waveform) }
        #if DEBUG
        // Testing aid: `-simpleSongTime 12.5` starts the video at that moment of the song,
        // as a scroll would.
        .task {
            guard DebugLaunch.once("simpleTimeline") else { return }
            let defaults = UserDefaults.standard
            if defaults.object(forKey: "simpleSongTime") != nil {
                setSongTime(defaults.double(forKey: "simpleSongTime"))
                onCommit()
            }
        }
        #endif
    }

    private var addMusicLane: some View {
        Button(action: onOpenMusic) {
            RoundedRectangle(cornerRadius: 6)
                .stroke(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .overlay {
                    Text("\(Image(systemName: "plus.circle.fill")) Add Music")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.accentColor)
                }
                .padding(.vertical, 6)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// An empty scroll view over the drawing: it gives the drag its feel (momentum, and
    /// settling on a hit or beat), and its offset is the song's moment at 0:00.
    private var scroller: some View {
        ScrollView(.horizontal) {
            Color.clear
                .frame(width: CGFloat((latestSongTime + Self.lead) * pointsPerSecond) + max(width, 1), height: Self.trackHeight)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        // A tap moves playback there, carrying on if it's playing.
        .onTapGesture { location in
            let time = Double(location.x - boxLeft) / pointsPerSecond
            player.seek(to: min(max(0, time), layout.videoDuration))
        }
        .scrollTargetBehavior(SongSnap(
            pointsPerSecond: pointsPerSecond, lead: Self.lead, bpm: music.effectiveBPM, waveform: waveform
        ))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
            // Only the user's scrolling moves the song; positioning it from code doesn't.
            guard phase == .interacting || phase == .decelerating || phase == .tracking else { return }
            setSongTime(Double(x) / pointsPerSecond - Self.lead)
        }
        .onScrollPhaseChange { old, new in
            phase = new
            if new == .idle, old != .idle, old != .animating {
                onSnap()
                onCommit()
            }
        }
        .onAppear(perform: scrollToSong)
        // Follows changes made in Advanced, or anywhere else.
        .onChange(of: music.songOffset) { if phase == .idle { scrollToSong() } }
        // The scale follows the width and the video's length.
        .onChange(of: pointsPerSecond) { if phase == .idle { scrollToSong() } }
        .accessibilityElement()
        .accessibilityLabel("Music")
        .accessibilityValue(songTimeAtStart < 0
            ? Text("The song starts \(RulerScale.label(-songTimeAtStart, step: 0.1)) into the video")
            : Text("The video starts \(RulerScale.label(songTimeAtStart, step: 0.1)) into the song"))
        .accessibilityAdjustableAction { direction in
            let step = music.effectiveBPM.map { Tempo.beatLength(bpm: $0) } ?? 0.1
            setSongTime(songTimeAtStart + (direction == .increment ? step : -step))
            onCommit()
        }
    }

    private func scrollToSong() {
        position.scrollTo(x: CGFloat((min(songTimeAtStart, latestSongTime) + Self.lead) * pointsPerSecond))
    }

    /// Starts the video at the song's moment `time`. The Opening, Days and the End line
    /// stay where they are; the End line is only pulled in if the song no longer reaches it.
    private func setSongTime(_ time: Double) {
        var layout = layout
        layout.setSongOffset(-min(max(-Self.lead, time), latestSongTime))
        layout.clampEnd()
        layout.apply(to: &music)
    }

    // MARK: - Drawing

    /// The song as a strip of rounded bars on a few set heights, after a song code rather
    /// than an exact waveform, thinner than the box so the box sits over it.
    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let layout = layout
        let pps = pointsPerSecond
        let stripHeight = size.height - 22
        let top = (size.height - stripHeight) / 2
        let middle = size.height / 2
        func x(_ videoTime: Double) -> CGFloat { boxLeft + CGFloat(videoTime * pps) }

        let songStart = x(layout.songOffset)
        let songEnd = x(layout.songEnd ?? layout.songOffset)
        context.fill(
            Path(roundedRect: CGRect(x: songStart, y: top, width: max(2, songEnd - songStart), height: stripHeight), cornerRadius: 8),
            with: .color(.secondary.opacity(0.15))
        )
        guard let waveform else {
            context.draw(Text("Loading music…").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: middle))
            return
        }
        // Bars a set distance apart, counted from the song's start so they move with it.
        let barWidth: CGFloat = 3
        let spacing: CGFloat = 6
        let barSeconds = Double(spacing) / pps
        let maxBar = stripHeight - 10
        let firstIndex = max(0, Int(((0 - songStart) / spacing).rounded(.down)))
        var barX = songStart + CGFloat(firstIndex) * spacing + spacing / 2
        while barX < min(size.width, songEnd - spacing / 2) {
            let videoTime = Double(barX - boxLeft) / pps
            let songTime = layout.songTime(at: videoTime)
            let level = Self.level(waveform, from: songTime - barSeconds / 2, to: songTime + barSeconds / 2, range: range)
            let barHeight = max(barWidth, CGFloat(level) * maxBar)
            let isHeard = videoTime >= 0 && videoTime <= layout.videoDuration
            context.fill(
                Path(roundedRect: CGRect(x: barX - barWidth / 2, y: middle - barHeight / 2, width: barWidth, height: barHeight), cornerRadius: barWidth / 2),
                with: .color(.primary.opacity(isHeard ? 0.75 : 0.22))
            )
            barX += spacing
        }

        // Playback: a needle from the box's left edge to its right, cut to the inside of
        // the box so its rounded corners trim it at the very start and end.
        if player.time > 0.01 || player.isPlaying {
            let playX = x(player.time)
            let inside = Self.boxRect(left: boxLeft, right: boxRight).insetBy(dx: 1.25, dy: 1.25)
            context.clip(to: Path(roundedRect: inside, cornerRadius: Self.boxCorner - 1.25))
            context.fill(
                Path(roundedRect: CGRect(x: playX - 1, y: 4, width: 2, height: size.height - 8), cornerRadius: 1),
                with: .color(theme.accentColor)
            )
        }
    }

    /// A bar's height, 0...1: the average loudness around it within the song's own range,
    /// rounded to one of seven steps, so the strip rises and falls in clear steps.
    private static func level(_ waveform: Waveform, from start: Double, to end: Double, range: ClosedRange<Double>) -> Double {
        let lower = max(0, Int(start * waveform.bucketsPerSecond))
        let upper = min(waveform.peaks.count, max(lower + 1, Int((end * waveform.bucketsPerSecond).rounded(.up))))
        guard lower < upper else { return 0.15 }
        let mean = waveform.peaks[lower..<upper].reduce(0) { $0 + Double($1) } / Double(upper - lower)
        let span = max(0.0001, range.upperBound - range.lowerBound)
        let scaled = min(1, max(0, (mean - range.lowerBound) / span))
        let steps = 7.0
        return 0.15 + 0.85 * (scaled * steps).rounded() / steps
    }

    /// From a little under the song's typical level to its loudest moments, measured over
    /// quarter-second stretches like the bars.
    private static func levelRange(_ waveform: Waveform?) -> ClosedRange<Double> {
        guard let waveform, !waveform.peaks.isEmpty else { return 0...1 }
        let stretch = max(1, Int(waveform.bucketsPerSecond / 4))
        var means: [Double] = []
        var index = 0
        while index < waveform.peaks.count {
            let end = min(waveform.peaks.count, index + stretch)
            means.append(waveform.peaks[index..<end].reduce(0) { $0 + Double($1) } / Double(end - index))
            index = end
        }
        means.sort()
        let low = means[Int(Double(means.count - 1) * 0.1)]
        let high = means[Int(Double(means.count - 1) * 0.98)]
        return high > low ? low...high : 0...max(high, 0.0001)
    }

    static let boxCorner: CGFloat = 10

    /// Where the box is drawn, in the track.
    static func boxRect(left: CGFloat, right: CGFloat) -> CGRect {
        CGRect(x: left, y: 2, width: right - left, height: trackHeight - 4)
    }

    /// The video: an outline in the accent, laid over the song.
    private var box: some View {
        let rect = Self.boxRect(left: boxLeft, right: boxRight)
        return RoundedRectangle(cornerRadius: Self.boxCorner)
            .stroke(theme.accentColor, lineWidth: 2.5)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Where the song settles after a scroll: on a strong hit close by, otherwise (with a
/// tempo) on the nearest beat, so the video always starts on the music. Dragged past the
/// line (the song starting after the video), it moves freely, catching only at 0:00.
struct SongSnap: ScrollTargetBehavior {
    let pointsPerSecond: Double
    /// Seconds the song can start after the video; the scroll offset starts there.
    let lead: Double
    let bpm: Double?
    let waveform: Waveform?

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let time = Double(target.rect.minX) / pointsPerSecond - lead
        guard let snapped = Self.snap(time, bpm: bpm, waveform: waveform) else { return }
        target.rect.origin.x = CGFloat((max(-lead, snapped) + lead) * pointsPerSecond)
    }

    static func snap(_ time: Double, bpm: Double?, waveform: Waveform?) -> Double? {
        if time < 0 { return time > -0.15 ? 0 : nil }
        if let peak = waveform?.strongPeak(near: time, tolerance: 0.12), peak >= 0 { return peak }
        guard let bpm else { return nil }
        return TrackLayout.beatSnapped(time, bpm: bpm, tolerance: Tempo.beatLength(bpm: bpm) / 2).map { max(0, $0) }
    }
}
