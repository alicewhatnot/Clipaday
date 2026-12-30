import ClipCore
import SwiftUI

/// The Timeline's Simple mode: one thing to change. The song scrolls past a fixed line
/// that marks the start of the video (0:00, where the Opening starts if there is one), so
/// whatever part of the song is under the line is what plays as the video begins. It
/// settles on a strong hit or a beat. Only the song moves: the Opening, Days and the End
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

    /// A fixed scale, so the song always moves at the same speed under a finger.
    static let pointsPerSecond: Double = 40
    /// How far the song can be dragged past the line, so it starts up to 5 s into the video.
    static let lead: Double = 5
    static let trackHeight: CGFloat = 76

    /// The fixed line, a quarter of the way in, so most of the view shows what follows it.
    private var lineX: CGFloat { (width * 0.25).rounded() }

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
                line
            }
        }
        .frame(height: Self.trackHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
                .frame(width: CGFloat((latestSongTime + Self.lead) * Self.pointsPerSecond) + max(width, 1), height: Self.trackHeight)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .scrollTargetBehavior(SongSnap(
            pointsPerSecond: Self.pointsPerSecond, lead: Self.lead, bpm: music.effectiveBPM, waveform: waveform
        ))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
            // Only the user's scrolling moves the song; positioning it from code doesn't.
            guard phase == .interacting || phase == .decelerating || phase == .tracking else { return }
            setSongTime(Double(x) / Self.pointsPerSecond - Self.lead)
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
        .onChange(of: width) { if phase == .idle { scrollToSong() } }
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
        position.scrollTo(x: CGFloat((min(songTimeAtStart, latestSongTime) + Self.lead) * Self.pointsPerSecond))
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

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let layout = layout
        let pps = Self.pointsPerSecond
        let top: CGFloat = 4
        let height = size.height - 8
        func x(_ videoTime: Double) -> CGFloat { lineX + CGFloat(videoTime * pps) }

        let songStart = x(layout.songOffset)
        let songEnd = x(layout.songEnd ?? layout.songOffset)
        context.fill(
            Path(roundedRect: CGRect(x: songStart, y: top, width: max(2, songEnd - songStart), height: height), cornerRadius: 6),
            with: .color(.secondary.opacity(0.18))
        )
        guard let waveform else {
            context.draw(Text("Loading waveform…").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
            return
        }
        let column: CGFloat = 2
        let middle = top + height / 2
        var columnX = max(0, songStart)
        while columnX < min(size.width, songEnd) {
            let videoTime = Double(columnX - lineX) / pps
            let songTime = layout.songTime(at: videoTime)
            let amplitude = CGFloat(waveform.peak(from: songTime, to: songTime + Double(column) / pps))
            let barHeight = max(1, amplitude * (height - 8))
            // Heard only inside the video: the part before the line, and after the End
            // line, is faint.
            let isHeard = videoTime >= 0 && videoTime <= layout.videoDuration
            context.fill(
                Path(CGRect(x: columnX, y: middle - barHeight / 2, width: column - 0.5, height: barHeight)),
                with: .color(.primary.opacity(isHeard ? 0.7 : 0.2))
            )
            columnX += column
        }

        // Where playback is, once it's moved off the start.
        let playX = x(player.time)
        if playX - lineX > 1, playX <= size.width {
            context.fill(Path(CGRect(x: playX - 1, y: top, width: 2, height: height)), with: .color(theme.accentColor))
        }
    }

    /// The fixed line: the start of the video.
    private var line: some View {
        Rectangle()
            .fill(.primary)
            .frame(width: 2, height: Self.trackHeight)
            .offset(x: lineX - 1)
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
