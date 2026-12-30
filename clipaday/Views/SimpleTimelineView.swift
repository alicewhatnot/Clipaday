import ClipCore
import SwiftUI

/// The Timeline's Simple mode: one thing to change. The Opening, Start at Playhead, Days
/// and the Ending sit in a fixed row; under them the song scrolls past a fixed line where
/// Days start, so whatever part of the song is under the line is where the clips begin.
/// It settles on a strong hit or a beat. Nothing else moves: the Opening, Days and the
/// End line keep their places, which Advanced mode can change.
struct SimpleTimelineView: View {
    @Binding var music: MusicSettings
    let clipLength: Double
    let clipCount: Int
    let waveform: Waveform?
    let player: TimelinePlayer
    let onOpenMusic: () -> Void
    let onAddBookend: (BookendSide) -> Void
    let onOpenBookend: (BookendSide) -> Void
    /// The song moved: rebuilds the sound, with the playhead moved by `shift`.
    let onCommit: (Double) -> Void
    /// The song settled on a hit or beat, for a light tick.
    let onSnap: () -> Void

    @Environment(\.appTheme) private var theme
    @State private var position = ScrollPosition(edge: .leading)
    @State private var phase: ScrollPhase = .idle
    @State private var width: CGFloat = 0

    /// A fixed scale, so the song always moves at the same speed under a finger.
    static let pointsPerSecond: Double = 40
    static let bookendWidth: CGFloat = 62
    static let buttonWidth: CGFloat = 132
    static let rowHeight: CGFloat = 40
    static let trackHeight: CGFloat = 76
    static let spacing: CGFloat = 6

    /// Where the fixed line is: under the middle of Start at Playhead.
    private var lineX: CGFloat { Self.bookendWidth + Self.spacing + Self.buttonWidth / 2 }

    private var layout: TrackLayout {
        TrackLayout(music: music, clipLength: clipLength, clipCount: clipCount)
    }

    /// The song's moment under the line, where Days start.
    private var songTimeAtLine: Double { music.clipsStart - music.songOffset }

    /// The latest moment Days can start in the song, leaving a little of it to hear.
    private var latestSongTime: Double { max(0, (music.song?.duration ?? 0) - 0.5) }

    var body: some View {
        VStack(spacing: 0) {
            blocksRow
            ZStack(alignment: .topLeading) {
                if music.song == nil {
                    addMusicLane
                } else {
                    Canvas { context, size in draw(in: &context, size: size) }
                        .allowsHitTesting(false)
                    scroller
                }
                line
            }
            .frame(height: Self.trackHeight)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if DEBUG
        // Testing aids: `-simpleSongTime 12.5` puts that moment of the song where Days
        // start, as a scroll would; `-simpleStartAfter 2` plays, then presses Start at
        // Playhead 2 s in.
        .task {
            guard DebugLaunch.once("simpleTimeline") else { return }
            let defaults = UserDefaults.standard
            if defaults.object(forKey: "simpleSongTime") != nil {
                setSongTime(defaults.double(forKey: "simpleSongTime"))
                onCommit(0)
            }
            let after = defaults.double(forKey: "simpleStartAfter")
            guard after > 0 else { return }
            while player.duration == 0 { try? await Task.sleep(for: .milliseconds(100)) }
            player.play()
            try? await Task.sleep(for: .seconds(after))
            startAtPlayhead()
        }
        #endif
    }

    // MARK: - The fixed row

    private var blocksRow: some View {
        HStack(spacing: Self.spacing) {
            bookend(.opening)
                .frame(width: Self.bookendWidth)
            Button(action: startAtPlayhead) {
                Label("Start at Playhead", systemImage: "arrow.right.to.line")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .frame(width: Self.buttonWidth)
            .disabled(music.song == nil || abs(player.time - music.clipsStart) < 0.05)
            .accessibilityLabel("Start Days at Playhead")
            .accessibilityHint("Moves the music so the moment that's playing is where the daily clips start.")
            daysBlock
            bookend(.ending)
                .frame(width: Self.bookendWidth)
        }
        .frame(height: Self.rowHeight)
        .padding(.bottom, 6)
    }

    private var daysBlock: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(theme.accentColor)
            .overlay {
                Text(clipCount == 1 ? "1 clip" : "\(clipCount) clips")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 4)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(clipCount == 1 ? "Days, 1 clip" : "Days, \(clipCount) clips")
    }

    /// The Opening or Ending: a bar that opens its settings, or a dashed hint that adds it.
    private func bookend(_ side: BookendSide) -> some View {
        let isOn = side == .opening ? music.opening.isOn : music.ending.isOn
        let title: LocalizedStringKey = side == .opening ? "Opening" : "Ending"
        return Button {
            if isOn { onOpenBookend(side) } else { onAddBookend(side) }
        } label: {
            Group {
                if isOn {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.accentColor.opacity(0.35))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.accentColor, lineWidth: 1))
                        .overlay { Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.primary) }
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .overlay {
                            VStack(spacing: 1) {
                                Image(systemName: "plus.circle")
                                Text(title)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? Text(title) : Text("Add \(Text(title))"))
    }

    // MARK: - The song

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
    /// settling on a hit or beat), and its offset is the song's moment under the line.
    private var scroller: some View {
        ScrollView(.horizontal) {
            Color.clear
                .frame(width: CGFloat(latestSongTime * Self.pointsPerSecond) + max(width, 1), height: Self.trackHeight)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .scrollTargetBehavior(SongSnap(
            pointsPerSecond: Self.pointsPerSecond, bpm: music.effectiveBPM, waveform: waveform
        ))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
            // Only the user's scrolling moves the song; positioning it from code doesn't.
            guard phase == .interacting || phase == .decelerating || phase == .tracking else { return }
            setSongTime(Double(x) / Self.pointsPerSecond)
        }
        .onScrollPhaseChange { old, new in
            phase = new
            if new == .idle, old != .idle, old != .animating {
                onSnap()
                onCommit(0)
            }
        }
        .onAppear { scrollToSong(animated: false) }
        .onChange(of: music.songOffset) { if phase == .idle { scrollToSong(animated: false) } }
        .onChange(of: music.clipsStart) { if phase == .idle { scrollToSong(animated: false) } }
        .accessibilityElement()
        .accessibilityLabel("Music")
        .accessibilityValue(Text("Days start \(RulerScale.label(songTimeAtLine, step: 0.1)) into the song"))
        .accessibilityAdjustableAction { direction in
            let step = music.effectiveBPM.map { Tempo.beatLength(bpm: $0) } ?? 0.1
            setSongTime(songTimeAtLine + (direction == .increment ? step : -step))
            onCommit(0)
        }
    }

    private func scrollToSong(animated: Bool) {
        let x = CGFloat(min(max(0, songTimeAtLine), latestSongTime) * Self.pointsPerSecond)
        if animated {
            withAnimation(.snappy) { position.scrollTo(x: x) }
        } else {
            position.scrollTo(x: x)
        }
    }

    /// Puts the song's moment `time` where Days start. Days, the Opening and the End line
    /// stay where they are; the End line is only pulled in if the song no longer reaches it.
    private func setSongTime(_ time: Double) {
        var layout = layout
        layout.setSongOffset(music.clipsStart - min(max(0, time), latestSongTime))
        layout.clampEnd()
        layout.apply(to: &music)
    }

    /// The moment playing now becomes where Days start, settling on a hit or beat close by.
    private func startAtPlayhead() {
        let playing = player.time
        var target = songTimeAtLine + (playing - music.clipsStart)
        if let snapped = SongSnap.snap(target, bpm: music.effectiveBPM, waveform: waveform) {
            target = snapped
        }
        setSongTime(target)
        scrollToSong(animated: true)
        onSnap()
        // Keeps playing the same moment of the song, now at the start of Days.
        onCommit(playing - music.clipsStart)
    }

    // MARK: - Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let layout = layout
        let pps = Self.pointsPerSecond
        let top: CGFloat = 4
        let height = size.height - 8
        func x(_ videoTime: Double) -> CGFloat { lineX + CGFloat((videoTime - layout.clipsStart) * pps) }

        // The song's extent, and Days behind it, so it's clear which part plays under the clips.
        let songStart = x(layout.songOffset)
        let songEnd = x(layout.songEnd ?? layout.songOffset)
        context.fill(
            Path(roundedRect: CGRect(x: songStart, y: top, width: max(2, songEnd - songStart), height: height), cornerRadius: 6),
            with: .color(.secondary.opacity(0.18))
        )
        let daysEnd = min(size.width, x(layout.clipsEnd))
        if daysEnd > lineX {
            context.fill(Path(CGRect(x: lineX, y: top, width: daysEnd - lineX, height: height)), with: .color(theme.accentColor.opacity(0.12)))
        }

        guard let waveform else {
            context.draw(Text("Loading waveform…").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
            return
        }
        let column: CGFloat = 2
        let middle = top + height / 2
        var columnX = max(0, songStart)
        while columnX < min(size.width, songEnd) {
            let videoTime = layout.clipsStart + Double(columnX - lineX) / pps
            let songTime = layout.songTime(at: videoTime)
            let amplitude = CGFloat(waveform.peak(from: songTime, to: songTime + Double(column) / pps))
            let barHeight = max(1, amplitude * (height - 8))
            // Heard only inside the video; the cut-off start is faint.
            let isHeard = videoTime >= 0 && videoTime <= layout.videoDuration
            context.fill(
                Path(CGRect(x: columnX, y: middle - barHeight / 2, width: column - 0.5, height: barHeight)),
                with: .color(.primary.opacity(isHeard ? 0.7 : 0.2))
            )
            columnX += column
        }

        // Where playback is, when it's away from the start of Days.
        let playX = x(player.time)
        if abs(playX - lineX) > 1, playX >= 0, playX <= size.width {
            context.fill(Path(CGRect(x: playX - 1, y: top, width: 2, height: height)), with: .color(theme.accentColor))
        }
    }

    /// The fixed line where Days start, from the button down through the song.
    private var line: some View {
        Rectangle()
            .fill(.primary)
            .frame(width: 2, height: Self.trackHeight + 6)
            .offset(x: lineX - 1, y: -6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Where the song settles after a scroll: on a strong hit close by, otherwise (with a
/// tempo) on the nearest beat, so Days always start on the music.
struct SongSnap: ScrollTargetBehavior {
    let pointsPerSecond: Double
    let bpm: Double?
    let waveform: Waveform?

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let time = Double(target.rect.minX) / pointsPerSecond
        guard let snapped = Self.snap(time, bpm: bpm, waveform: waveform) else { return }
        target.rect.origin.x = CGFloat(max(0, snapped) * pointsPerSecond)
    }

    static func snap(_ time: Double, bpm: Double?, waveform: Waveform?) -> Double? {
        if let peak = waveform?.strongPeak(near: time, tolerance: 0.12), peak >= 0 { return peak }
        guard let bpm else { return nil }
        return TrackLayout.beatSnapped(time, bpm: bpm, tolerance: Tempo.beatLength(bpm: bpm) / 2).map { max(0, $0) }
    }
}
