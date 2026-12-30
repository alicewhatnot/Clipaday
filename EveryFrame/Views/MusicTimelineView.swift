import MainFrame
import SwiftUI

/// Two tracks on a shared ruler, like a music editor: Days (the daily clips) as one block
/// with a mark at every cut, with the Opening and Ending as labelled bars on either side,
/// and the song as its waveform. Drag a track to move it, the Ending's edge to shorten it,
/// the End line's handle on the ruler to move where the video finishes, the playhead's
/// handle to scrub, the ruler or empty space to scroll, and pinch to zoom. Tap the Opening
/// or Ending to open its settings.
///
/// Only the view (`viewport`) and the timeline positions in `music` change here; files
/// never do.
struct MusicTimelineView: View {
    @Binding var music: MusicSettings
    let clipLength: Double
    let clipCount: Int
    let waveform: Waveform?
    let player: TimelinePlayer
    @Binding var viewport: TimelineViewport
    @Binding var isFollowing: Bool
    /// Tapping the song lane: adds music when there's none, or opens the Music editor.
    var onOpenMusic: () -> Void = {}
    /// Tapping the "Opening" or "Ending" hint beside Days, shown while it's off.
    var onAddBookend: (BookendSide) -> Void = { _ in }
    /// Tapping the Opening or Ending bar.
    var onOpenBookend: (BookendSide) -> Void = { _ in }
    /// A drag moved a track. `shift` is how far both moved back to leave no gap at 0:00.
    let onCommit: (_ shift: Double) -> Void

    @Environment(\.appTheme) private var theme
    @State private var drag: Drag?
    @State private var pinchStart: TimelineViewport?
    /// Where the current drag last snapped to, so each new snap gives one tick.
    @State private var snapTarget: Double?
    @State private var isBlocked = false
    @State private var snapCount = 0
    /// Lights up the End line's handle briefly when the Ending is dragged against it.
    @State private var isEndHighlighted = false
    @State private var highlightTask: Task<Void, Never>?
    @State private var blockCount = 0

    static let rulerHeight: CGFloat = 24
    static let clipsHeight: CGFloat = 40
    static let songHeight: CGFloat = 52
    static let gap: CGFloat = 6
    static let height = rulerHeight + gap + clipsHeight + gap + songHeight + 4
    /// The End line's handle: a flag on the ruler, just after the line.
    static let endFlagWidth: CGFloat = 36

    private enum Mode { case scrub, scroll, clips, song, endLine, endingEdge, openingEdge }

    private struct Drag {
        let mode: Mode
        let clipsStart: Double
        let songOffset: Double
        let viewStart: Double
    }

    private static var tracksTop: CGFloat { rulerHeight + gap }
    private static var tracksBottom: CGFloat { tracksTop + clipsHeight + gap + songHeight }

    private var layout: TrackLayout {
        TrackLayout(music: music, clipLength: clipLength, clipCount: clipCount)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Canvas { context, size in
                draw(in: &context, size: size)
            }
            .contentShape(.rect)
            .gesture(dragGesture(width: width))
            .simultaneousGesture(pinchGesture(width: width))
            .accessibilityElement(children: .ignore)
            .accessibilityChildren { accessibilityTracks }
        }
        .frame(height: Self.height)
        .sensoryFeedback(.impact(weight: .light), trigger: snapCount)
        .sensoryFeedback(.impact(weight: .light), trigger: blockCount)
        // Keeps the playhead on screen while playing, until the user scrolls away.
        .onChange(of: player.time) { _, time in
            guard player.isPlaying, isFollowing else { return }
            if time > viewport.start + viewport.visibleDuration * 0.9 || time < viewport.start {
                viewport.scroll(toStart: time - viewport.visibleDuration * 0.1)
            }
        }
    }

    // MARK: - Drawing

    private func x(_ time: Double, width: CGFloat) -> CGFloat {
        CGFloat((time - viewport.start) / viewport.visibleDuration) * width
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let width = size.width
        let layout = layout
        let pointsPerSecond = Double(width) / viewport.visibleDuration
        let clipsTop = Self.rulerHeight + Self.gap
        let songTop = clipsTop + Self.clipsHeight + Self.gap
        let accent = theme.accentColor

        drawRuler(in: &context, width: width, pointsPerSecond: pointsPerSecond)

        let zeroX = x(0, width: width)
        let endX = x(layout.videoDuration, width: width)
        let tracksHeight = Self.tracksBottom - Self.tracksTop

        // Outside the video, before 0:00 and after its end, is shaded the same way: the
        // song can reach into it, but nothing there is heard or seen.
        if zeroX > 0 {
            context.fill(Path(CGRect(x: 0, y: Self.tracksTop, width: zeroX, height: tracksHeight)), with: .color(.secondary.opacity(0.16)))
        }
        if endX < width {
            context.fill(Path(CGRect(x: endX, y: Self.tracksTop, width: width - endX, height: tracksHeight)), with: .color(.secondary.opacity(0.16)))
        }

        // Lanes behind both tracks, across the video only.
        for (top, height) in [(clipsTop, Self.clipsHeight), (songTop, Self.songHeight)] {
            context.fill(Path(roundedRect: CGRect(x: zeroX, y: top, width: endX - zeroX, height: height), cornerRadius: 6), with: .color(.secondary.opacity(0.08)))
        }

        // The empty parts of the video, before Days and after them where there's no
        // Opening or Ending: the page's background, so they read as empty.
        let blackAfterStart = layout.endingRange?.upperBound ?? layout.clipsEnd
        for range in [0...(layout.openingRange?.lowerBound ?? layout.clipsStart), blackAfterStart...layout.videoDuration] where range.upperBound - range.lowerBound > 0.0001 {
            let left = x(range.lowerBound, width: width)
            let rect = CGRect(x: left, y: clipsTop, width: x(range.upperBound, width: width) - left, height: Self.clipsHeight)
            context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(theme.canvas))
        }
        if let opening = layout.openingRange {
            drawBookend(in: &context, range: opening, side: .opening, top: clipsTop, width: width)
        }
        if let ending = layout.endingRange {
            drawBookend(in: &context, range: ending, side: .ending, top: clipsTop, width: width)
        }

        // The clips as one block, with a mark at each cut.
        let clipsRect = CGRect(
            x: x(layout.clipsStart, width: width), y: clipsTop,
            width: max(2, CGFloat(layout.clipsDuration * pointsPerSecond)), height: Self.clipsHeight
        )
        context.fill(Path(roundedRect: clipsRect, cornerRadius: 6), with: .color(accent))
        drawCuts(in: &context, width: width, top: clipsTop, pointsPerSecond: pointsPerSecond, layout: layout)

        drawSong(in: &context, width: width, top: songTop, pointsPerSecond: pointsPerSecond, layout: layout)

        // The video's two edges, drawn firmly so it's clear where it begins and ends.
        for edge in [zeroX, endX] where edge >= -2 && edge <= width + 2 {
            context.fill(Path(CGRect(x: edge - 1, y: Self.tracksTop - 2, width: 2, height: tracksHeight + 4)), with: .color(.primary.opacity(0.75)))
        }
        drawEndFlag(in: &context, x: endX, width: width)
        drawHint(in: &context, side: .opening, width: width)
        drawHint(in: &context, side: .ending, width: width)

        // Where the clips start, drawn down through the waveform to line up with a beat.
        let startX = x(layout.clipsStart, width: width)
        context.fill(Path(CGRect(x: startX - 1, y: clipsTop, width: 2, height: songTop + Self.songHeight - clipsTop)), with: .color(accent))

        // The playhead, with its handle on the ruler.
        let playX = x(player.time, width: width)
        if playX >= -10, playX <= width + 10 {
            context.fill(Path(CGRect(x: playX - 1, y: 0, width: 2, height: size.height)), with: .color(.primary))
            var handle = Path()
            handle.move(to: CGPoint(x: playX - 7, y: 0))
            handle.addLine(to: CGPoint(x: playX + 7, y: 0))
            handle.addLine(to: CGPoint(x: playX + 7, y: 10))
            handle.addLine(to: CGPoint(x: playX, y: 17))
            handle.addLine(to: CGPoint(x: playX - 7, y: 10))
            handle.closeSubpath()
            context.fill(handle, with: .color(.primary))
        }
    }

    /// The End line's handle: a flag on the ruler, hanging after the line, so it can't be
    /// mistaken for the Ending's handle on its bar. Lit up briefly when the Ending is
    /// dragged against it.
    private func drawEndFlag(in context: inout GraphicsContext, x endX: CGFloat, width: CGFloat) {
        guard endX >= -Self.endFlagWidth, endX <= width + 4 else { return }
        var flag = Path()
        flag.move(to: CGPoint(x: endX - 1, y: 0))
        flag.addLine(to: CGPoint(x: endX + Self.endFlagWidth, y: 0))
        flag.addLine(to: CGPoint(x: endX + Self.endFlagWidth - 6, y: 8))
        flag.addLine(to: CGPoint(x: endX + Self.endFlagWidth, y: 16))
        flag.addLine(to: CGPoint(x: endX - 1, y: 16))
        flag.closeSubpath()
        context.fill(flag, with: .color(isEndHighlighted ? theme.accentColor : .primary.opacity(0.8)))
        context.draw(
            Text("End").font(.caption2.weight(.bold)).foregroundStyle(theme.canvas),
            at: CGPoint(x: endX + (Self.endFlagWidth - 6) / 2, y: 8)
        )
        context.fill(Path(CGRect(x: endX - 1, y: 0, width: 2, height: Self.tracksTop)), with: .color(.primary.opacity(0.75)))
    }

    /// The Opening or Ending on the Days track: a lighter, striped bar with its name, so
    /// it isn't told apart by colour alone. Each has a grip on its outer edge (the
    /// Opening's left, the Ending's right) to shorten it.
    private func drawBookend(in context: inout GraphicsContext, range: ClosedRange<Double>, side: BookendSide, top: CGFloat, width: CGFloat) {
        let title: LocalizedStringKey = side == .opening ? "Opening" : "Ending"
        // The label sits a little away from the grip.
        let nudge: CGFloat = side == .opening ? 5 : -5
        let left = x(range.lowerBound, width: width)
        let right = x(range.upperBound, width: width)
        guard right > -10, left < width + 10 else { return }
        let rect = CGRect(x: left, y: top, width: max(2, right - left), height: Self.clipsHeight)
        let shape = Path(roundedRect: rect.insetBy(dx: 1, dy: 0), cornerRadius: 6)
        context.fill(shape, with: .color(theme.accentColor.opacity(0.3)))
        var stripes = context
        stripes.clip(to: shape)
        var x = rect.minX - rect.height
        while x < rect.maxX {
            var line = Path()
            line.move(to: CGPoint(x: x, y: rect.maxY))
            line.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            stripes.stroke(line, with: .color(theme.accentColor.opacity(0.25)), lineWidth: 3)
            x += 10
        }
        context.stroke(shape, with: .color(theme.accentColor), lineWidth: 1.5)
        // Its name, when there's room for it.
        let label = context.resolve(Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.primary))
        let visibleLeft = max(rect.minX, 0)
        let visibleRight = min(rect.maxX, width)
        if label.measure(in: CGSize(width: 200, height: 20)).width + 18 <= visibleRight - visibleLeft {
            context.draw(label, at: CGPoint(x: (visibleLeft + visibleRight) / 2 + nudge, y: rect.midY))
        } else if visibleRight - visibleLeft >= 30 {
            // Too narrow for its name: its symbol, as on the export screen's row.
            context.draw(
                Text(Image(systemName: side == .ending ? "photo.badge.checkmark" : "text.below.photo")).font(.caption2).foregroundStyle(.primary),
                at: CGPoint(x: (visibleLeft + visibleRight) / 2 + nudge, y: rect.midY)
            )
        }
        let grip = CGRect(x: side == .opening ? rect.minX + 4 : rect.maxX - 9, y: rect.midY - 10, width: 5, height: 20)
        context.fill(Path(roundedRect: grip, cornerRadius: 2.5), with: .color(theme.accentColor))
    }

    private func drawRuler(in context: inout GraphicsContext, width: CGFloat, pointsPerSecond: Double) {
        let step = RulerScale.step(visibleDuration: viewport.visibleDuration, width: Double(width))
        let minor = step / 5
        var tick = (viewport.start / minor).rounded(.down) * minor
        while tick <= viewport.end + minor {
            let tickX = x(tick, width: width)
            let isMajor = abs((tick / step).rounded() - tick / step) < 0.001
            let height: CGFloat = isMajor ? 8 : 4
            context.fill(Path(CGRect(x: tickX, y: Self.rulerHeight - height, width: 1, height: height)), with: .color(.secondary.opacity(tick < 0 ? 0.3 : 0.7)))
            if isMajor, tick >= -0.0001 {
                context.draw(
                    Text(RulerScale.label(max(0, tick), step: step)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary),
                    at: CGPoint(x: tickX + 3, y: 7), anchor: .leading
                )
            }
            tick += minor
        }
    }

    /// Every cut where there's room to see it. Zoomed out, only every nth is drawn, so a
    /// year of clips reads as a rhythm rather than a solid block of lines.
    private func drawCuts(in context: inout GraphicsContext, width: CGFloat, top: CGFloat, pointsPerSecond: Double, layout: TrackLayout) {
        guard clipCount > 1, clipLength > 0 else { return }
        let spacing = clipLength * pointsPerSecond
        var stride = 1
        while Double(stride) * spacing < 6 { stride *= 2 }
        let first = max(1, Int(((viewport.start - layout.clipsStart) / clipLength).rounded(.down)))
        let last = min(clipCount - 1, Int(((viewport.end - layout.clipsStart) / clipLength).rounded(.up)))
        guard first <= last else { return }
        let opacity = stride == 1 ? 0.9 : 0.5
        var index = (first / stride) * stride
        if index < 1 { index = stride }
        while index <= last {
            let cutX = x(layout.clipsStart + Double(index) * clipLength, width: width)
            context.fill(Path(CGRect(x: cutX - 0.5, y: top + 4, width: 1, height: Self.clipsHeight - 8)), with: .color(theme.canvas.opacity(opacity)))
            index += stride
        }
    }

    private func drawSong(in context: inout GraphicsContext, width: CGFloat, top: CGFloat, pointsPerSecond: Double, layout: TrackLayout) {
        guard let songDuration = layout.songDuration else {
            // No song: the lane offers to add one, centred on what's on screen.
            let rect = CGRect(x: 8, y: top + 6, width: width - 16, height: Self.songHeight - 12)
            context.stroke(Path(roundedRect: rect, cornerRadius: 6), with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            context.draw(
                Text("\(Image(systemName: "plus.circle.fill")) Add Music").font(.subheadline.weight(.medium)).foregroundStyle(theme.accentColor),
                at: CGPoint(x: rect.midX, y: rect.midY)
            )
            return
        }
        let songStart = x(layout.songOffset, width: width)
        let songEnd = x(layout.songEnd ?? layout.songOffset + songDuration, width: width)
        let songRect = CGRect(x: songStart, y: top, width: max(2, songEnd - songStart), height: Self.songHeight)
        context.fill(Path(roundedRect: songRect, cornerRadius: 6), with: .color(.secondary.opacity(0.18)))

        // The parts of the video without music: the page's background, as empty parts of
        // Days are.
        for range in layout.silentRanges {
            let left = max(0, x(range.lowerBound, width: width))
            let right = min(width, x(range.upperBound, width: width))
            guard right > left else { continue }
            context.fill(Path(roundedRect: CGRect(x: left, y: top, width: right - left, height: Self.songHeight), cornerRadius: 6), with: .color(theme.canvas))
        }

        guard let waveform else {
            context.draw(Text("Loading waveform…").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: max(songStart, 0) + 70, y: top + Self.songHeight / 2))
            return
        }
        let column: CGFloat = 2
        let secondsPerColumn = Double(column) / pointsPerSecond
        var columnX = max(0, songStart)
        let middle = top + Self.songHeight / 2
        while columnX < min(width, songEnd) {
            let videoTime = viewport.start + Double(columnX) / pointsPerSecond
            let songTime = layout.songTime(at: videoTime)
            let amplitude = CGFloat(waveform.peak(from: songTime, to: songTime + secondsPerColumn))
            let barHeight = max(1, amplitude * (Self.songHeight - 10))
            // The cut-off start, and anything past the video's end, isn't heard.
            let isHeard = videoTime >= 0 && videoTime <= layout.videoDuration
            context.fill(
                Path(CGRect(x: columnX, y: middle - barHeight / 2, width: column - 0.5, height: barHeight)),
                with: .color(.primary.opacity(isHeard ? 0.7 : 0.2))
            )
            columnX += column
        }
    }

    // MARK: - Gestures

    private func time(atX x: CGFloat, width: CGFloat) -> Double {
        viewport.start + Double(x / width) * viewport.visibleDuration
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let pointsPerSecond = Double(width) / viewport.visibleDuration
                if drag == nil { drag = Drag(mode: mode(at: value.startLocation, width: width), clipsStart: music.clipsStart, songOffset: music.songOffset, viewStart: viewport.start) }
                guard let drag else { return }
                let moved = Double(value.translation.width) / pointsPerSecond
                switch drag.mode {
                case .scrub:
                    player.seek(to: time(atX: value.location.x, width: width))
                case .scroll:
                    guard abs(value.translation.width) > 3 else { return }
                    isFollowing = false
                    viewport.scroll(toStart: drag.viewStart - moved)
                case .clips:
                    let start = max(0, drag.clipsStart + moved)
                    // Onto a strong hit or a beat of the song when very close, with a tick
                    // for each, and gently onto 0:00 when the Opening is on.
                    let hasSong = music.song != nil
                    let snap = TrackLayout.daysSnap(
                        start, songOffset: music.songOffset, bpm: hasSong ? music.effectiveBPM : nil,
                        waveform: hasSong ? waveform : nil, isOpeningOn: music.opening.isOn,
                        tolerance: beatTolerance(pointsPerSecond), zeroTolerance: 10 / pointsPerSecond,
                        loopPeriod: layout.songLoopPeriod
                    )
                    noteSnap(snap)
                    music.clipsStart = snap ?? start
                case .song:
                    var layout = layout
                    // Lands back on 0:00 when dragged near it, so the song can start
                    // exactly with the video again.
                    var offset = drag.songOffset + moved
                    let snapped = abs(offset) <= 10 / pointsPerSecond
                    if snapped { offset = 0 }
                    noteSnap(snapped ? 0 : nil)
                    layout.setSongOffset(offset)
                    music.songOffset = layout.songOffset
                case .endLine:
                    guard abs(value.translation.width) > 2 else { return }
                    var layout = layout
                    let tolerance = 10 / pointsPerSecond
                    var target = time(atX: value.location.x, width: width)
                    // Lands on the end of Days, the song's end (to finish with the music),
                    // or a whole number of beats after Days.
                    var snap: Double? = target - layout.clipsEnd <= tolerance ? layout.clipsEnd : nil
                    // With looping, the end of whichever repeat is nearest.
                    var songEnd = layout.songDuration.map { $0 + layout.songOffset }
                    if let end = songEnd, let period = layout.songLoopPeriod, target > end {
                        songEnd = end + ((target - end) / period).rounded() * period
                    }
                    if let songEnd, songEnd > layout.clipsEnd, abs(target - songEnd) <= tolerance {
                        snap = songEnd
                    } else if snap == nil, let beat = TrackLayout.beatSnapped(target - layout.clipsEnd, bpm: music.effectiveBPM, tolerance: beatTolerance(pointsPerSecond)) {
                        snap = layout.clipsEnd + beat
                    }
                    // It goes no further than 10 s past the last thing; a tick when it stops.
                    if target >= layout.maxVideoDuration { snap = layout.maxVideoDuration }
                    target = snap ?? target
                    layout.setEnd(target, snap: tolerance)
                    noteSnap(snap)
                    layout.apply(to: &music)
                case .endingEdge:
                    guard abs(value.translation.width) > 2 else { return }
                    var layout = layout
                    var target = time(atX: value.location.x, width: width)
                    var snap: Double?
                    if let beat = TrackLayout.beatSnapped(target - layout.clipsEnd, bpm: music.effectiveBPM, tolerance: beatTolerance(pointsPerSecond)), beat > 0 {
                        snap = layout.clipsEnd + beat
                        target = layout.clipsEnd + beat
                    }
                    let blocked = layout.setEndingEdge(target, snap: 10 / pointsPerSecond)
                    if blocked {
                        // It can't pass the End line: a light tap, and the line's handle lights up.
                        if !isBlocked { blockCount += 1 }
                        flashEndHandle()
                        snapTarget = nil
                    } else {
                        noteSnap(snap)
                    }
                    isBlocked = blocked
                    layout.apply(to: &music)
                case .openingEdge:
                    guard abs(value.translation.width) > 2 else { return }
                    var layout = layout
                    var target = time(atX: value.location.x, width: width)
                    var snap: Double?
                    // Whole beats before Days, as the Ending snaps to beats after them.
                    if let beat = TrackLayout.beatSnapped(layout.clipsStart - target, bpm: music.effectiveBPM, tolerance: beatTolerance(pointsPerSecond)), beat > 0 {
                        snap = layout.clipsStart - beat
                        target = layout.clipsStart - beat
                    }
                    let blocked = layout.setOpeningEdge(target, snap: 10 / pointsPerSecond)
                    if blocked {
                        // It can't pass 0:00: a light tap.
                        if !isBlocked { blockCount += 1 }
                        snapTarget = nil
                    } else {
                        noteSnap(snap)
                    }
                    isBlocked = blocked
                    layout.apply(to: &music)
                }
            }
            .onEnded { value in
                defer {
                    drag = nil
                    snapTarget = nil
                    isBlocked = false
                }
                guard let drag else { return }
                switch drag.mode {
                case .scroll:
                    let isTap = abs(value.translation.width) <= 3
                    // A tap on the ruler moves the playhead there; on the empty song lane,
                    // it adds music.
                    let tapTime = time(atX: value.location.x, width: width)
                    let isOnDays = value.startLocation.y >= Self.tracksTop && value.startLocation.y < Self.tracksTop + Self.clipsHeight
                    if isTap, value.startLocation.y <= Self.rulerHeight {
                        player.seek(to: tapTime)
                    } else if isTap, let side = [BookendSide.opening, .ending].first(where: { hintRect($0, width: width)?.contains(value.startLocation) == true }) {
                        onAddBookend(side)
                    } else if isTap, isOnDays, layout.openingRange?.contains(tapTime) == true {
                        onOpenBookend(.opening)
                    } else if isTap, isOnDays, layout.endingRange?.contains(tapTime) == true {
                        onOpenBookend(.ending)
                    } else if isTap, music.song == nil, value.startLocation.y >= Self.tracksTop + Self.clipsHeight + Self.gap, value.startLocation.y <= Self.tracksBottom {
                        onOpenMusic()
                    }
                case .endLine, .endingEdge:
                    if abs(value.translation.width) > 2 {
                        music.endingIsDefaultLength = false
                        onCommit(0)
                    } else if drag.mode == .endingEdge {
                        onOpenBookend(.ending)
                    }
                case .openingEdge:
                    if abs(value.translation.width) > 2 {
                        onCommit(0)
                    } else {
                        onOpenBookend(.opening)
                    }
                case .song where abs(value.translation.width) <= 3:
                    // A tap on the song opens the Music editor.
                    music.songOffset = drag.songOffset
                    onOpenMusic()
                case .clips, .song:
                    var layout = layout
                    let shift = layout.closeGap()
                    layout.clampEnd()
                    layout.apply(to: &music)
                    if drag.mode == .clips, abs(music.clipsStart - drag.clipsStart) > 0.0001 {
                        music.openingIsDefaultLength = false
                    }
                    onCommit(shift)
                case .scrub:
                    break
                }
            }
    }

    /// How close a strong hit or a beat must be to snap: about 8 points on screen, never
    /// more than 0.08 s (so Days don't lock onto every beat when zoomed out) or less than
    /// 0.02 s.
    private func beatTolerance(_ pointsPerSecond: Double) -> Double {
        min(0.08, max(0.02, 8 / pointsPerSecond))
    }

    /// A light tick each time a drag lands on something new to snap to.
    private func noteSnap(_ target: Double?) {
        if let target, snapTarget.map({ abs($0 - target) > 0.0001 }) ?? true {
            snapCount += 1
        }
        snapTarget = target
    }

    /// The hint to add the Opening (just before 0:00) or the Ending (just after the End
    /// line) on the Days track, while it's off. Nil when it's on or off screen.
    private func hintRect(_ side: BookendSide, width: CGFloat) -> CGRect? {
        let size = CGSize(width: Self.hintWidth, height: Self.clipsHeight)
        let top = Self.tracksTop
        switch side {
        case .opening:
            guard !music.opening.isOn else { return nil }
            let rect = CGRect(origin: CGPoint(x: x(0, width: width) - 6 - size.width, y: top), size: size)
            return rect.maxX > 0 && rect.minX < width ? rect : nil
        case .ending:
            guard !music.ending.isOn else { return nil }
            let rect = CGRect(origin: CGPoint(x: x(layout.videoDuration, width: width) + 6, y: top), size: size)
            return rect.maxX > 0 && rect.minX < width ? rect : nil
        }
    }

    static let hintWidth: CGFloat = 58

    private func drawHint(in context: inout GraphicsContext, side: BookendSide, width: CGFloat) {
        guard let rect = hintRect(side, width: width) else { return }
        let shape = Path(roundedRect: rect, cornerRadius: 6)
        context.fill(shape, with: .color(theme.canvas.opacity(0.6)))
        context.stroke(shape, with: .color(.secondary.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        context.draw(
            Text(Image(systemName: "plus.circle")).font(.caption).foregroundStyle(.secondary),
            at: CGPoint(x: rect.midX, y: rect.midY - 8)
        )
        context.draw(
            Text(side == .opening ? "Opening" : "Ending").font(.caption2).foregroundStyle(.secondary),
            at: CGPoint(x: rect.midX, y: rect.midY + 9)
        )
    }

    private func flashEndHandle() {
        isEndHighlighted = true
        highlightTask?.cancel()
        highlightTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            isEndHighlighted = false
        }
    }

    /// What a drag starting at `point` does: on the ruler, the playhead's handle scrubs and
    /// the End line's flag moves the End line; on the Days track, the Ending's grip resizes
    /// it and Days move; a track moves that track, and anywhere else scrolls.
    private func mode(at point: CGPoint, width: CGFloat) -> Mode {
        let layout = layout
        let clipsTop = Self.rulerHeight + Self.gap
        let songTop = clipsTop + Self.clipsHeight + Self.gap
        let time = time(atX: point.x, width: width)
        if point.y <= Self.rulerHeight + 4 {
            let endX = x(layout.videoDuration, width: width)
            let playDistance = abs(point.x - x(player.time, width: width))
            let isOnFlag = point.x >= endX - 8 && point.x <= endX + Self.endFlagWidth + 4
            if isOnFlag, playDistance > 6 || point.x > endX + 4 { return .endLine }
            return playDistance <= 22 ? .scrub : .scroll
        }
        if point.y >= clipsTop, point.y < songTop, let ending = layout.endingRange,
           abs(point.x - x(ending.upperBound, width: width)) <= 16 {
            return .endingEdge
        }
        // The Opening's grip: near its left edge, and before Days start, so even a thin
        // Opening can be grabbed and lengthened again.
        if point.y >= clipsTop, point.y < songTop, let opening = layout.openingRange,
           abs(point.x - x(opening.lowerBound, width: width)) <= 16,
           point.x < x(opening.upperBound, width: width) {
            return .openingEdge
        }
        if point.y >= clipsTop, point.y < songTop, time >= layout.clipsStart, time <= layout.clipsEnd {
            return .clips
        }
        if point.y >= songTop, let songEnd = layout.songEnd,
           time >= layout.songOffset, time <= songEnd {
            return .song
        }
        return .scroll
    }

    /// Zooms around the fingers.
    private func pinchGesture(width: CGFloat) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = viewport }
                guard var start = pinchStart else { return }
                let anchor = start.start + Double(value.startLocation.x / width) * start.visibleDuration
                start.zoom(by: value.magnification, around: anchor)
                viewport = start
                isFollowing = false
            }
            .onEnded { _ in pinchStart = nil }
    }

    // MARK: - VoiceOver

    /// The tracks and playhead as adjustable elements, as the canvas has no parts of its own.
    @ViewBuilder
    private var accessibilityTracks: some View {
        let layout = layout
        Color.clear
            .accessibilityElement()
            .accessibilityLabel("Playhead")
            .accessibilityValue(Self.spoken(player.time))
            .accessibilityAdjustableAction { direction in
                player.seek(to: player.time + (direction == .increment ? 1 : -1))
            }
        ForEach([BookendSide.opening, .ending].filter { !($0 == .opening ? music.opening.isOn : music.ending.isOn) }, id: \.self) { side in
            Color.clear
                .accessibilityElement()
                .accessibilityLabel(side == .opening ? "Add Opening" : "Add Ending")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onAddBookend(side) }
        }
        if layout.openingRange != nil {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("Opening")
                .accessibilityValue(String(localized: "\(Self.spoken(layout.openingShownLength)) long"))
                .accessibilityHint("Swipe up or down to change its length. Double-tap for its settings.")
                .accessibilityAdjustableAction { direction in
                    guard let opening = layout.openingRange else { return }
                    var layout = layout
                    layout.setOpeningEdge(opening.lowerBound + (direction == .increment ? -0.1 : 0.1))
                    layout.apply(to: &music)
                    onCommit(0)
                }
                .accessibilityAction { onOpenBookend(.opening) }
        }
        Color.clear
            .accessibilityElement()
            .accessibilityLabel("Days")
            .accessibilityValue(String(localized: "Start at \(Self.spoken(layout.clipsStart))"))
            .accessibilityHint("Swipe up or down to move the daily clips by a tenth of a second.")
            .accessibilityAdjustableAction { direction in
                var layout = layout
                layout.nudgeClips(by: direction == .increment ? 0.1 : -0.1)
                layout.apply(to: &music)
                onCommit(0)
            }
        if let ending = layout.endingRange {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("Ending")
                .accessibilityValue(String(localized: "\(Self.spoken(ending.upperBound - ending.lowerBound)) long"))
                .accessibilityHint("Swipe up or down to change its length. Double-tap for its settings.")
                .accessibilityAdjustableAction { direction in
                    var layout = layout
                    if layout.setEndingEdge(ending.upperBound + (direction == .increment ? 0.1 : -0.1)) { flashEndHandle() }
                    layout.apply(to: &music)
                    music.endingIsDefaultLength = false
                    onCommit(0)
                }
                .accessibilityAction { onOpenBookend(.ending) }
        }
        Color.clear
            .accessibilityElement()
            .accessibilityLabel("End Line")
            .accessibilityValue(layout.endPadding > 0
                ? String(localized: "\(Self.spoken(layout.videoDuration)), \(Self.spoken(layout.endPadding)) after the last clip")
                : String(localized: "\(Self.spoken(layout.videoDuration)), as the last clip ends"))
            .accessibilityHint("Swipe up or down to let the music run on after the last clip.")
            .accessibilityAdjustableAction { direction in
                var layout = layout
                layout.setEnd(layout.videoDuration + (direction == .increment ? 0.5 : -0.5))
                layout.apply(to: &music)
                music.endingIsDefaultLength = false
                onCommit(0)
            }
        if music.song == nil {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("Add Music")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onOpenMusic() }
        }
        if music.song != nil {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("Song")
                .accessibilityAction(named: "Open Music") { onOpenMusic() }
                .accessibilityValue(layout.songOffset < 0
                    ? String(localized: "Starts \(Self.spoken(-layout.songOffset)) into the song")
                    : String(localized: "Starts at \(Self.spoken(layout.songOffset))"))
                .accessibilityHint("Swipe up or down to move the song by a tenth of a second.")
                .accessibilityAdjustableAction { direction in
                    var layout = layout
                    layout.setSongOffset(layout.songOffset + (direction == .increment ? 0.1 : -0.1))
                    let shift = layout.closeGap()
                    layout.apply(to: &music)
                    onCommit(shift)
                }
        }
    }

    static func spoken(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds)).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 2)))
    }
}

/// The whole project in miniature, whatever the zoom: from the song's start (before 0:00
/// when it's cut off) to whichever ends last, with both tracks, the part without music,
/// the video's edges, the playhead and the part shown above. Drag the highlight to scroll,
/// tap to jump, pinch to zoom, double-tap to fit. Only the view changes here.
struct TimelineOverview: View {
    let layout: TrackLayout
    let time: Double
    @Binding var viewport: TimelineViewport
    @Binding var isFollowing: Bool
    /// Zooms by a factor, around the playhead if it's on screen, otherwise the centre.
    let zoom: (Double) -> Void

    @Environment(\.appTheme) private var theme
    @State private var dragOffset: Double?
    @State private var pinchStart: TimelineViewport?

    private static let minimumHighlight = 0.08
    private static let barHeight: CGFloat = 36

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            RepeatingButton("Zoom Out", systemImage: "minus.magnifyingglass") { zoom(1 / 1.25) }
            GeometryReader { geometry in
                let width = geometry.size.width
                Canvas { context, size in draw(in: &context, size: size) }
                    .contentShape(.rect)
                    .gesture(dragGesture(width: width))
                    .simultaneousGesture(pinchGesture(width: width))
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        viewport.fit()
                        isFollowing = true
                    })
                    .accessibilityElement()
                    .accessibilityLabel("Overview")
                    .accessibilityValue(String(localized: "Showing \(MusicTimelineView.spoken(viewport.start)) to \(MusicTimelineView.spoken(viewport.end)). The video is \(MusicTimelineView.spoken(layout.videoDuration)) long."))
                    .accessibilityHint("Swipe up or down to scroll. Double-tap to show everything.")
                    .accessibilityAdjustableAction { direction in
                        viewport.scroll(toStart: viewport.start + viewport.visibleDuration * (direction == .increment ? 0.5 : -0.5))
                    }
                    .accessibilityAction(named: "Show Everything") { viewport.fit() }
            }
            RepeatingButton("Zoom In", systemImage: "plus.magnifyingglass") { zoom(1.25) }
        }
        .frame(height: Self.barHeight + 16)
    }

    /// Fraction of the bar's width for a time, across everything the timeline can show.
    private func fraction(_ time: Double) -> Double {
        (time - viewport.lowerBound) / viewport.span
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        func x(_ time: Double) -> CGFloat { CGFloat(min(max(fraction(time), 0), 1)) * size.width }
        let bar = CGRect(x: 0, y: 0, width: size.width, height: Self.barHeight)
        let half = bar.height / 2
        context.fill(Path(roundedRect: bar, cornerRadius: 6), with: .color(.secondary.opacity(0.1)))
        // Outside the video, shaded as on the timeline.
        context.fill(Path(CGRect(x: 0, y: 0, width: x(0), height: bar.height)), with: .color(.secondary.opacity(0.16)))
        context.fill(Path(CGRect(x: x(layout.videoDuration), y: 0, width: size.width - x(layout.videoDuration), height: bar.height)), with: .color(.secondary.opacity(0.16)))
        // Clips on top, the page's background around them, as on the timeline.
        context.fill(Path(CGRect(x: x(0), y: 4, width: x(layout.videoDuration) - x(0), height: half - 6)), with: .color(theme.canvas))
        context.fill(Path(CGRect(x: x(layout.clipsStart), y: 4, width: x(layout.clipsEnd) - x(layout.clipsStart), height: half - 6)), with: .color(theme.accentColor))
        // The Opening and Ending, lighter and outlined, as on the timeline.
        for range in [layout.openingRange, layout.endingRange].compactMap(\.self) {
            let rect = CGRect(x: x(range.lowerBound), y: 4, width: x(range.upperBound) - x(range.lowerBound), height: half - 6)
            context.fill(Path(rect), with: .color(theme.canvas))
            context.fill(Path(rect), with: .color(theme.accentColor.opacity(0.35)))
            context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(theme.accentColor), lineWidth: 1)
        }
        // The whole song underneath, stronger where it's heard.
        if let songEnd = layout.songEnd {
            let songRect = CGRect(x: x(layout.songOffset), y: half + 2, width: x(songEnd) - x(layout.songOffset), height: half - 6)
            context.fill(Path(songRect), with: .color(.primary.opacity(0.18)))
        }
        if let music = layout.musicRange {
            context.fill(Path(CGRect(x: x(music.lowerBound), y: half + 2, width: x(music.upperBound) - x(music.lowerBound), height: half - 6)), with: .color(.primary.opacity(0.45)))
        }
        // The video's edges, and their times underneath.
        for edge in [0, layout.videoDuration] {
            context.fill(Path(CGRect(x: x(edge) - 1, y: 0, width: 2, height: bar.height)), with: .color(.primary.opacity(0.75)))
        }
        context.draw(
            Text(RulerScale.label(0, step: 1)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary),
            at: CGPoint(x: x(0), y: bar.maxY + 2), anchor: x(0) < 16 ? .topLeading : .top
        )
        context.draw(
            Text(RulerScale.label(layout.videoDuration, step: 1)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary),
            at: CGPoint(x: x(layout.videoDuration), y: bar.maxY + 2), anchor: x(layout.videoDuration) > size.width - 16 ? .topTrailing : .top
        )
        // What's shown above.
        let highlight = viewport.highlight(minimumWidth: Self.minimumHighlight)
        let rect = CGRect(x: CGFloat(highlight.start) * size.width, y: 0, width: CGFloat(highlight.width) * size.width, height: bar.height)
        context.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(.primary.opacity(0.12)))
        context.stroke(Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 5), with: .color(.primary.opacity(0.8)), lineWidth: 2)
        // The playhead.
        context.fill(Path(CGRect(x: x(time) - 1, y: 0, width: 2, height: bar.height)), with: .color(.primary))
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard pinchStart == nil else { return }
                let highlight = viewport.highlight(minimumWidth: Self.minimumHighlight)
                let startFraction = Double(value.startLocation.x / width)
                if dragOffset == nil {
                    // Grabbing the highlight keeps it under the finger; elsewhere jumps there.
                    let inside = startFraction >= highlight.start && startFraction <= highlight.start + highlight.width
                    dragOffset = inside ? startFraction - (highlight.start + highlight.width / 2) : 0
                }
                let centre = viewport.lowerBound + (Double(value.location.x / width) - (dragOffset ?? 0)) * viewport.span
                viewport.centre(on: centre)
                isFollowing = false
            }
            .onEnded { _ in dragOffset = nil }
    }

    /// Zooms the timeline above around the part of the project under the fingers.
    private func pinchGesture(width: CGFloat) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = viewport }
                guard var start = pinchStart else { return }
                let anchor = start.lowerBound + Double(value.startLocation.x / width) * start.span
                start.zoom(by: value.magnification, around: anchor)
                viewport = start
                isFollowing = false
            }
            .onEnded { _ in pinchStart = nil }
    }
}

/// A button that repeats while held, for zooming.
struct RepeatingButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void
    @State private var repeatTask: Task<Void, Never>?

    init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3)
            .foregroundStyle(.tint)
            .frame(width: 40, height: 36)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard repeatTask == nil else { return }
                        action()
                        repeatTask = Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            while !Task.isCancelled {
                                action()
                                try? await Task.sleep(for: .milliseconds(70))
                            }
                        }
                    }
                    .onEnded { _ in
                        repeatTask?.cancel()
                        repeatTask = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
