import ClipCore
import SwiftUI

/// The full timeline for an export: the Days block (with the Opening and Ending around
/// it) above the song, on a shared ruler, with playback of the exact mix. Works with or
/// without a song; without one, the song lane offers to add music.
struct TimelineEditorView: View {
    @Binding var music: MusicSettings
    /// Shared with the export screen's slider.
    @Binding var clipLength: Double
    let items: [ExportItem]
    let settings: ExportSettings
    let onAddMusic: () -> Void
    /// Opens the Opening or Ending settings, from a tap on its bar.
    let onOpenBookend: (BookendSide) -> Void

    @State private var player = TimelinePlayer()
    @State private var waveform: Waveform?
    @State private var viewport = TimelineViewport(total: 1)
    @State private var isFollowing = true
    /// Set by "Start Clips at Playhead" while playing: zooms in on the new start once it stops.
    @State private var zoomsWhenStopped = false
    @State private var snapCount = 0
    @State private var clipSoundAtDragStart: Double?
    @State private var musicSoundAtDragStart: Double?
    /// The clip preview opens large; it can be made small to give the timeline room.
    @State private var isPreviewLarge = true
    @State private var stills = BookendStills()
    @Environment(\.appTheme) private var theme

    var body: some View {
        Form {
            Section {
                ClipLengthControl(clipLength: $clipLength, bpm: music.effectiveBPM)
            } header: {
                Text("Length of Each Clip")
            } footer: {
                if music.effectiveBPM != nil {
                    Text("Every clip lasts this many beats.")
                }
            }
            soundLevelsSection
        }
        // Pinned above the form, like the export preview, so the timeline stays in view.
        .safeAreaInset(edge: .top, spacing: 0) {
            timelinePanel
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(theme.canvas)
        }
        .canvasFormBackground()
        .onAppear {
            updateViewportBounds()
            viewport.fit()
        }
        .onDisappear { player.stop() }
        // The waveform, read once per song and cached.
        .task(id: music.song?.path) {
            waveform = nil
            guard let song = music.song, let url = try? MusicLibrary.url(for: song) else { return }
            waveform = try? await WaveformService.waveform(for: url, cacheKey: song.path)
        }
        // The preview's sound follows everything except dragging, which reloads when it ends.
        .task(id: PlayerKey(music: music.playerKey, clipLength: clipLength, clips: items.map { "\($0.mediaPath)#\($0.sound.effective)" })) {
            await player.load(items: items, clipLength: clipLength, music: music)
        }
        .onChange(of: layout.projectRange) { updateViewportBounds() }
        .onChange(of: player.isPlaying) { _, playing in
            if !playing, zoomsWhenStopped {
                zoomsWhenStopped = false
                withAnimation(.snappy) { viewport.show(music.clipsStart, visible: 3) }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: snapCount)
        #if DEBUG
        // Testing aids: `-musicPlay YES` plays once loaded; `-musicStartClipsAfter 1.3`
        // presses Start Clips at Playhead 1.3 s into playback; `-musicZoom 4` zooms in;
        // `-songOffset " -2.5"` places the song (the space stops it reading as a flag);
        // `-endPadding 2` moves the End line 2 s after the last clip; `-smallPreview YES`.
        .task {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: "songOffset") != nil {
                var layout = layout
                layout.setSongOffset(defaults.double(forKey: "songOffset"))
                layout.closeGap()
                layout.apply(to: &music)
            }
            if defaults.object(forKey: "endPadding") != nil { music.endPadding = max(0, defaults.double(forKey: "endPadding")) }
            if defaults.bool(forKey: "smallPreview") { isPreviewLarge = false }
            if defaults.double(forKey: "musicZoom") > 0 { viewport.zoom(by: defaults.double(forKey: "musicZoom"), around: 0) }
            guard defaults.bool(forKey: "musicPlay") else { return }
            while player.duration == 0 { try? await Task.sleep(for: .milliseconds(100)) }
            player.play()
            let after = defaults.double(forKey: "musicStartClipsAfter")
            guard after > 0 else { return }
            try? await Task.sleep(for: .seconds(after))
            startClipsHere()
        }
        #endif
    }

    // MARK: - Timeline

    private var layout: TrackLayout {
        TrackLayout(music: music, clipLength: clipLength, clipCount: items.count)
    }

    private var timelinePanel: some View {
        VStack(spacing: 8) {
            if isPreviewLarge {
                posterView(large: true)
            }
            HStack(spacing: 12) {
                if !isPreviewLarge {
                    posterView(large: false)
                }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if player.isPlaying {
                        player.pause()
                    } else {
                        isFollowing = true
                        player.play()
                    }
                }
                .labelStyle(.iconOnly)
                .font(.title2)
                .frame(width: 44, height: 44)
                .contentTransition(.symbolEffect(.replace))
                .disabled(player.isPreparing && player.duration == 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(RulerScale.label(player.time, step: 0.1)) / \(RulerScale.label(layout.videoDuration, step: 1))")
                        .font(.subheadline.monospacedDigit())
                    if player.isPreparing {
                        Text("Preparing sound…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer()
            }

            MusicTimelineView(
                music: $music, clipLength: clipLength, clipCount: items.count, waveform: waveform,
                player: player, viewport: $viewport, isFollowing: $isFollowing,
                onAddMusic: onAddMusic, onOpenBookend: onOpenBookend
            ) { shift in
                reloadPlayer(shift: shift)
            }

            TimelineOverview(layout: layout, time: player.time, viewport: $viewport, isFollowing: $isFollowing) { factor in
                zoom(by: factor)
            }

            Button {
                startClipsHere()
            } label: {
                Label("Start Days at Playhead", systemImage: "arrow.right.to.line")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .font(.subheadline)
            .accessibilityHint("Moves the start of the daily clips to where the playhead is.")

            VStack(alignment: .leading, spacing: 2) {
                if music.song != nil {
                    Text(music.effectiveBPM == nil
                         ? "Tip: starting on a strong beat works best."
                         : "Tip: starting on a strong beat works best. The rest of your clips will then follow the beat.")
                }
                Text("Drag the End line on the ruler to choose where the video finishes.")
                // Only when it reads differently: a song a fraction of a second short of
                // the video isn't worth a note.
                if let end = layout.musicEndsEarly, RulerScale.label(end, step: 1) != RulerScale.label(layout.videoDuration, step: 1) {
                    if end < layout.clipsEnd {
                        Text("Music ends at \(RulerScale.label(end, step: 1)). Your video is \(RulerScale.label(layout.videoDuration, step: 1)) long, so the clips will carry on without it.")
                    } else {
                        Text("Music ends at \(RulerScale.label(end, step: 1)), before the video ends at \(RulerScale.label(layout.videoDuration, step: 1)).")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The picture at the playhead, in the export's shape. Large, it has a button to make
    /// it small; small, tapping it makes it large again.
    private func posterView(large: Bool) -> some View {
        Color.black
            .aspectRatio(CGFloat(settings.ratio.widthUnits) / CGFloat(settings.ratio.heightUnits), contentMode: .fit)
            .overlay { TimelineFrame(player: player, music: music, clipLength: clipLength, items: items, settings: settings, stills: stills) }
            .clipped()
            .clipShape(.rect(cornerRadius: large ? 10 : 4))
            .overlay(alignment: .topTrailing) {
                if large {
                    Button("Make Preview Smaller", systemImage: "arrow.down.right.and.arrow.up.left") {
                        withAnimation(.snappy) { isPreviewLarge = false }
                    }
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(.black.opacity(0.45), in: .circle)
                    .padding(8)
                }
            }
            .frame(maxWidth: large ? .infinity : nil, maxHeight: large ? 220 : 56)
            .frame(height: large ? nil : 56)
            .contentShape(.rect)
            .onTapGesture {
                guard !large else { return }
                withAnimation(.snappy) { isPreviewLarge = true }
            }
            .accessibilityElement(children: large ? .contain : .ignore)
            .accessibilityLabel(large ? "" : "Clip Preview")
            .accessibilityAddTraits(large ? [] : .isButton)
            .accessibilityHint(large ? "" : "Makes the preview larger.")
    }

    /// The timeline can show the whole project, with a little shaded space past either
    /// end so the video's edges are easy to see and the End line can be dragged later.
    private func updateViewportBounds() {
        let project = layout.projectRange
        // About 12% each side: room for the End line's flag when everything is shown.
        let margin = max(0.4, (project.upperBound - project.lowerBound) * 0.12)
        viewport.setTotal(project.upperBound + margin, lowerBound: project.lowerBound - margin)
    }

    private func reloadPlayer(shift: Double) {
        Task { await player.load(items: items, clipLength: clipLength, music: music, shift: shift) }
    }

    /// Around the playhead if it's on screen, otherwise the middle of the view.
    private func zoom(by factor: Double) {
        let anchor = viewport.contains(player.time) ? player.time : viewport.start + viewport.visibleDuration / 2
        viewport.zoom(by: factor, around: anchor)
    }

    /// Days start at the playhead, on a strong beat if one is very close. Works while
    /// playing, so it can be pressed on the moment.
    private func startClipsHere() {
        var target = player.time
        if let waveform, music.song != nil, let peak = waveform.strongPeak(near: target - music.songOffset, tolerance: 0.08) {
            target = peak + music.songOffset
            snapCount += 1
        }
        var layout = layout
        layout.clipsStart = max(0, target)
        let shift = layout.closeGap()
        layout.apply(to: &music)
        music.openingIsDefaultLength = false
        reloadPlayer(shift: shift)
        if player.isPlaying {
            zoomsWhenStopped = true
        } else {
            withAnimation(.snappy) { viewport.show(music.clipsStart, visible: 3) }
        }
    }

    // MARK: - Sound levels

    /// How loud the clips' own sound and the song are in this video. The clips' level
    /// multiplies each clip's level from its day page, without changing it.
    private var soundLevelsSection: some View {
        Section {
            SoundLevelRow(title: "Clips", level: $music.clipSound, dragStart: $clipSoundAtDragStart)
            if music.song != nil {
                SoundLevelRow(title: "Music", level: $music.musicSound, dragStart: $musicSoundAtDragStart)
            }
        } header: {
            Text("Sound Levels")
        } footer: {
            Text("A clip muted on its day stays muted.")
        }
    }
}

/// A mute button and a slider for one sound level.
struct SoundLevelRow: View {
    let title: LocalizedStringKey
    @Binding var level: SoundLevel
    @Binding var dragStart: Double?

    var body: some View {
        let percent = level.effective.formatted(.percent.precision(.fractionLength(0)))
        HStack(spacing: 12) {
            Button(level.isMuted ? "Unmute" : "Mute",
                   systemImage: level.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                level.toggleMute()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 28)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityLabel(Text(level.isMuted ? "Unmute \(Text(title))" : "Mute \(Text(title))"))
            Text(title)
                .frame(width: 52, alignment: .leading)
            Slider(value: Binding(
                get: { level.effective },
                set: { level.slide(to: $0, restoring: dragStart ?? level.volume) }
            ), in: 0...1) { editing in
                dragStart = editing ? level.volume : nil
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(percent)
            Text(percent)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: level.isMuted)
    }
}

/// The picture at the playhead: the day clip there, or the Opening or Ending as it looks
/// at that moment of its fade, or black.
private struct TimelineFrame: View {
    let player: TimelinePlayer
    let music: MusicSettings
    let clipLength: Double
    let items: [ExportItem]
    let settings: ExportSettings
    let stills: BookendStills

    var body: some View {
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: clipLength, clipCount: items.count)
        let fps = Double(ExportSettings.framesPerSecond)
        let frame = Int(player.time * fps)
        let composed = ExportComposer.compose(music: music, clipLength: clipLength, items: items, day: items.first?.day ?? .today)
        if let plan = [composed.opening, composed.ending].compactMap({ $0 }).first(where: { frame >= $0.startFrame && frame < $0.startFrame + $0.frames }) {
            BookendCardView(
                image: stills.image(for: plan.background) ?? stills.image(for: plan.fallback),
                quarterTurns: Self.quarterTurns(plan.background),
                text: plan.text,
                blackness: 1 - ExportService.alpha(plan, index: frame - plan.startFrame),
                ratio: settings.ratio,
                framing: settings.framing
            )
        } else if let index = timeline.clipIndex(at: player.time), let image = player.poster(for: index, in: items) {
            QuarterTurned(quarterTurns: items[index].quarterTurns) {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
    }

    private static func quarterTurns(_ background: BookendPlan.Background) -> Int {
        switch background {
        case .black: 0
        case .freezeFrame(let item, _, _), .media(let item): item.quarterTurns
        }
    }
}

private struct PlayerKey: Equatable {
    let music: MusicSettings.PlayerKey
    let clipLength: Double
    let clips: [String]
}
