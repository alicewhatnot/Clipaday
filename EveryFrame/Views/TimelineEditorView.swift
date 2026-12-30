import MainFrame
import SwiftUI

/// The full timeline for an export: the Days block (with the Opening and Ending around
/// it) above the song, on a shared ruler, with playback of the exact mix. Works with or
/// without a song; without one, the song lane offers to add music.
///
/// Edits go to a working copy first, handed to the export screen once they pause (and
/// when the page closes). Every step of a drag otherwise redrew the export screen under
/// the Timeline as well, which for a year of clips made dragging stutter.
struct TimelineEditorView: View {
    @Binding var music: MusicSettings
    @Binding var clipLength: Double
    let items: [ExportItem]
    let itemsVersion: Int
    let settings: ExportSettings
    let onOpenMusic: () -> Void
    let onOpenBookend: (BookendSide) -> Void
    let onAddBookend: (BookendSide) -> Void

    /// Changes not yet handed to the export screen.
    @State private var working: MusicSettings?
    @State private var handOver: Task<Void, Never>?
    /// The last value handed over, so its own change isn't taken for one from elsewhere.
    @State private var handedOver: MusicSettings?

    var body: some View {
        TimelineEditorContent(
            music: Binding(get: { working ?? music }, set: { change($0) }),
            clipLength: $clipLength, items: items, itemsVersion: itemsVersion, settings: settings,
            onOpenMusic: { handOverNow(); onOpenMusic() },
            onOpenBookend: { handOverNow(); onOpenBookend($0) },
            onAddBookend: { side in handOverNow(); onAddBookend(side) }
        )
        // A change made elsewhere wins: the Music editor opened over this page, or Back's
        // Discard putting everything back.
        .onChange(of: music) { _, new in
            guard new != handedOver else { return }
            handOver?.cancel()
            handOver = nil
            working = nil
        }
        .onDisappear(perform: handOverNow)
    }

    private func change(_ value: MusicSettings) {
        working = value
        handOver?.cancel()
        handOver = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            handOverNow()
        }
    }

    /// The "Music ends at…" note, or nil: see `TrackLayout.loopNeed`.
    static func musicEndsEarlyNote(_ layout: TrackLayout) -> String? {
        TimelineEditorContent.contentMusicEndsEarlyNote(layout)
    }

    private func handOverNow() {
        handOver?.cancel()
        handOver = nil
        guard let working else { return }
        handedOver = working
        music = working
        self.working = nil
    }
}

private struct TimelineEditorContent: View {
    @Binding var music: MusicSettings
    /// Shared with the export screen's slider.
    @Binding var clipLength: Double
    let items: [ExportItem]
    /// Changes whenever any of `items` does, so work can be keyed on it instead of on
    /// every clip.
    let itemsVersion: Int
    let settings: ExportSettings
    /// Adds music, or opens the Music editor, from a tap on the song lane.
    let onOpenMusic: () -> Void
    /// Opens the Opening or Ending settings, from a tap on its bar.
    let onOpenBookend: (BookendSide) -> Void
    /// Turns the Opening or Ending on, from its hint beside Days.
    let onAddBookend: (BookendSide) -> Void

    @State private var player = TimelinePlayer()
    @State private var waveform: Waveform?
    @State private var viewport = TimelineViewport(total: 1)
    @State private var isFollowing = true
    @State private var snapCount = 0
    @State private var clipSoundAtDragStart: Double?
    @State private var musicSoundAtDragStart: Double?
    /// The clip preview opens small, leaving room to scroll the settings; it can be made large.
    @State private var isPreviewLarge = false
    /// The timeline's width, so there's room either side for the Opening and Ending hints.
    @State private var timelineWidth: CGFloat = 0
    @State private var stills = BookendStills()
    @State private var composedCache = ComposedCache()
    /// Simple shows only the song to scroll under where Days start; Advanced, everything.
    @AppStorage(AppSettings.timelineSimple) private var isSimple = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        Form {
            Section {
                ClipLengthControl(clipLength: $clipLength, music: $music)
            } header: {
                Text("Length of Each Clip")
            } footer: {
                if music.effectiveBPM != nil {
                    if music.clipsInSeconds {
                        Label("In seconds, clips won't change in time with the music.", systemImage: "exclamationmark.triangle")
                    } else {
                        Text("Every clip lasts this many beats.")
                    }
                }
            }
            if music.song != nil {
                loopSection
            }
            soundLevelsSection
        }
        // Pinned above the form, like the export preview, so the timeline stays in view.
        .safeAreaInset(edge: .top, spacing: 0) {
            timelinePanel
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(theme.canvas)
                // Tracks and the ruler have fixed heights and it's pinned, so its text
                // stays at the default size; the form below grows in full.
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .canvasFormBackground()
        .onAppear {
            updateViewportBounds()
            viewport.frame(layout.clipsStart...layout.clipsEnd)
        }
        .onDisappear { player.stop() }
        // The waveform, read once per song and cached.
        .task(id: music.song?.path) {
            waveform = nil
            guard let song = music.song, let url = try? MusicLibrary.url(for: song) else { return }
            // A song synced from another device may still be in iCloud.
            await MediaStore.download([url])
            waveform = try? await WaveformService.waveform(for: url, cacheKey: song.path)
        }
        // The preview's sound follows everything except dragging, which reloads when it ends.
        .task(id: PlayerKey(music: music.playerKey, clipLength: clipLength, clips: itemsVersion)) {
            await player.load(items: items, clipLength: clipLength, music: music)
        }
        .onChange(of: layout.projectRange) { updateViewportBounds() }
        .onChange(of: music.opening.isOn) { updateViewportBounds() }
        .onChange(of: music.ending.isOn) { updateViewportBounds() }
        .sensoryFeedback(.impact(weight: .light), trigger: snapCount)
        #if DEBUG
        // Testing aids: `-musicPlay YES` plays once loaded; `-musicStartClipsAfter 1.3`
        // presses Start at Playhead 1.3 s into playback; `-musicZoom 4` zooms in;
        // `-songOffset " -2.5"` places the song (the space stops it reading as a flag);
        // `-endPadding 2` moves the End line 2 s after the last clip; `-smallPreview YES`.
        .task {
            guard DebugLaunch.once("timeline") else { return }
            let defaults = UserDefaults.standard
            if defaults.object(forKey: "songOffset") != nil {
                var layout = layout
                layout.setSongOffset(defaults.double(forKey: "songOffset"))
                layout.closeGap()
                layout.apply(to: &music)
            }
            if defaults.object(forKey: "endPadding") != nil { music.endPadding = max(0, defaults.double(forKey: "endPadding")) }
            if defaults.bool(forKey: "largePreview") { isPreviewLarge = true }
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
            Text("Simple lines up the music. Advanced also moves the Opening, Days and the End line.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Timeline", selection: $isSimple) {
                Text("Simple").tag(true)
                Text("Advanced").tag(false)
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: isSimple)
            if isPreviewLarge {
                posterView(large: true)
            }
            HStack(spacing: 12) {
                if !isPreviewLarge {
                    posterView(large: false)
                    PreviewSizeButton(isLarge: $isPreviewLarge)
                        .padding(.trailing, 4)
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
                // Back to 0:00, playing straight away.
                Button("Restart", systemImage: "arrow.counterclockwise") {
                    isFollowing = true
                    player.seek(to: 0)
                    player.play()
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 32, height: 44)
                // Sits close to Play, as its partner, rather than a row's spacing away.
                .padding(.leading, -10)
                .disabled(player.isPreparing && player.duration == 0)
                .accessibilityHint("Plays the video from the start.")
                // Centred in the space left after the buttons.
                VStack(spacing: 2) {
                    Text("\(RulerScale.label(player.time, step: 0.1)) / \(RulerScale.label(layout.videoDuration, step: 1))")
                        .font(.subheadline.monospacedDigit())
                    if player.isPreparing {
                        Text("Preparing sound…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }

            if isSimple {
                SimpleTimelineView(
                    music: $music, clipLength: clipLength, clipCount: items.count, waveform: waveform,
                    player: player, onOpenMusic: onOpenMusic,
                    onCommit: { reloadPlayer(shift: 0) }, onSnap: { snapCount += 1 }
                )
                Text(music.song == nil
                     ? "Add music, then slide it under the box to choose what plays."
                     : "Slide the music under the box to choose what plays.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                MusicTimelineView(
                    music: $music, clipLength: clipLength, clipCount: items.count, waveform: waveform,
                    player: player, viewport: $viewport, isFollowing: $isFollowing,
                    onOpenMusic: onOpenMusic, onAddBookend: onAddBookend, onOpenBookend: onOpenBookend
                ) { shift in
                    reloadPlayer(shift: shift)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    timelineWidth = width
                    updateViewportBounds()
                    // Opens on Days, centred; double-tapping the bar still shows everything.
                    viewport.frame(layout.clipsStart...layout.clipsEnd)
                }

                TimelineOverview(layout: layout, time: player.time, viewport: $viewport, isFollowing: $isFollowing) { factor in
                    zoom(by: factor)
                }

                // Just the button, half the width so the panel stays compact. (The hint that
                // sat above it was removed: the export screen's Timeline row explains it.)
                VStack(spacing: 8) {
                    Button {
                        startClipsHere()
                    } label: {
                        Label("Start at Playhead", systemImage: "arrow.right.to.line")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.subheadline)
                    .containerRelativeFrame(.horizontal) { width, _ in width / 2 }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Start Days at Playhead")
                    .accessibilityHint("Moves the start of the daily clips to where the playhead is.")
                }

            }

            VStack(alignment: .leading, spacing: 2) {
                // Only when it reads differently: a song a fraction of a second short of
                // the video isn't worth a note.
                if let note = Self.contentMusicEndsEarlyNote(layout) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(note)
                        Spacer(minLength: 0)
                        Button("Loop Music", systemImage: "repeat") { music.loopsSong = true }
                            .buttonStyle(.bordered)
                            .font(.caption.weight(.medium))
                            .fixedSize()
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
            .overlay {
                TimelineFrame(
                    player: player, music: music, clipLength: clipLength, items: items,
                    composed: composedCache.value(music: music, clipLength: clipLength, items: items, version: itemsVersion),
                    settings: settings, stills: stills
                )
            }
            .clipped()
            .clipShape(.rect(cornerRadius: large ? 10 : 4))
            .frame(maxWidth: large ? .infinity : nil, maxHeight: large ? 220 : 56)
            .frame(height: large ? nil : 56)
            .modifier(PreviewTapModifier(isLarge: $isPreviewLarge, large: large))
    }

    /// The timeline can show the whole project, with a little shaded space past either
    /// end so the video's edges are easy to see and the End line can be dragged later.
    private func updateViewportBounds() {
        let project = layout.projectRange
        let span = project.upperBound - project.lowerBound
        // About 12% each side: room for the End line's flag when everything is shown,
        // and more beside an Opening or Ending that's off, for its hint.
        let hintPoints = MusicTimelineView.hintWidth + 10
        let width = max(Double(timelineWidth), 4 * hintPoints)
        let hintMargin = span * hintPoints / (width - 2 * hintPoints)
        let base = max(0.4, span * 0.12)
        let before = music.opening.isOn ? base : max(base, hintMargin)
        let after = music.ending.isOn ? base : max(base, hintMargin)
        viewport.setTotal(project.upperBound + after, lowerBound: project.lowerBound - before)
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
        if music.song != nil, let snap = TrackLayout.daysSnap(
            target, songOffset: music.songOffset, bpm: music.effectiveBPM, waveform: waveform,
            isOpeningOn: false, tolerance: 0.08, zeroTolerance: 0, loopPeriod: layout.songLoopPeriod
        ) {
            target = snap
            snapCount += 1
        }
        var layout = layout
        layout.clipsStart = max(0, target)
        let shift = layout.closeGap()
        layout.apply(to: &music)
        music.openingIsDefaultLength = false
        reloadPlayer(shift: shift)
        // Keeps the user's zoom; only scrolls if the new start is off screen.
        if !player.isPlaying, !viewport.contains(music.clipsStart) {
            withAnimation(.snappy) { viewport.scroll(toStart: music.clipsStart - viewport.visibleDuration * 0.1) }
        }
    }

    /// Said when the song stops before the video does, beside the timeline and (in
    /// Simple) as Done is pressed. Nil when it doesn't, or it's only a fraction of a
    /// second short: not worth a note.
    /// The note for a song that stops before the content (Days and the Ending) ends, with
    /// looping off; nil otherwise. A song that only stops in the black after the content
    /// needs no warning. Every music-length note and alert uses this.
    fileprivate static func contentMusicEndsEarlyNote(_ layout: TrackLayout) -> String? {
        guard let end = layout.musicEndsBeforeContent,
              RulerScale.label(end, step: 1) != RulerScale.label(layout.contentEnd, step: 1) else { return nil }
        let endText = RulerScale.label(end, step: 1)
        let videoText = RulerScale.label(layout.videoDuration, step: 1)
        let contentText = RulerScale.label(layout.contentEnd, step: 1)
        return end < layout.clipsEnd
            ? String(localized: "Music ends at \(endText). Your video is \(videoText) long, so the clips will carry on without it.")
            : String(localized: "Music ends at \(endText), before the Ending finishes at \(contentText).")
    }

    // MARK: - Looping

    /// Repeats the song to the End line, so it covers the Opening, Days and Ending, with
    /// an optional fade between repeats.
    private var loopSection: some View {
        let need = layout.loopNeed
        let isGreyedOut = need == .notNeeded
        return Section {
            // Greyed out while the song lasts the whole video, showing off; the user's own
            // choice is kept underneath and comes back once looping matters again.
            Toggle("Loop Music", isOn: Binding(
                get: { music.loopsSong && !isGreyedOut },
                set: { music.loopsSong = $0 }
            ))
            .disabled(isGreyedOut)
            if music.loopsSong, !isGreyedOut {
                Picker("Fade Between Loops", selection: $music.loopFade) {
                    ForEach(MusicSettings.songFadeChoices(bpm: music.effectiveBPM), id: \.self) { option in
                        Text(BookendEditorView.title(option)).tag(option)
                    }
                }
            }
        } footer: {
            // The fade advice only once it's on, beside the fade it explains.
            if isGreyedOut {
                Text("Music doesn't need looping, as it lasts for the whole video.")
            } else if !music.loopsSong {
                Text("Repeats the song until the video ends.")
            } else if music.song?.loopsSeamlessly == true {
                Text("Repeats the song until the video ends. This song is made to loop, so it needs no fade.")
            } else {
                Text("Repeats the song until the video ends. A short fade smooths the join if the song wasn't made to loop.")
            }
        }
        .sensoryFeedback(.selection, trigger: music.loopsSong)
        .sensoryFeedback(.selection, trigger: music.loopFade)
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
            // Sized for "100%", so the row never wraps or shifts as the value changes.
            Text("100%")
                .hidden()
                .overlay(alignment: .trailing) { Text(percent) }
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.secondary)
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
    /// Laid out once by the export screen: this redraws on every tick of playback.
    let composed: ExportComposer.Result
    let settings: ExportSettings
    let stills: BookendStills

    var body: some View {
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: clipLength, clipCount: items.count)
        let fps = Double(ExportSettings.framesPerSecond)
        let frame = Int(player.time * fps)
        if let plan = [composed.opening, composed.ending].compactMap({ $0 }).first(where: { frame >= $0.startFrame && frame < $0.startFrame + $0.frames }) {
            BookendCardView(
                image: stills.image(for: plan.background) ?? stills.image(for: plan.fallback),
                quarterTurns: Self.quarterTurns(plan.background),
                text: plan.text,
                font: plan.font,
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

/// The Opening, Days and Ending laid out, worked out again only when something it uses
/// changes: the preview frame that uses it redraws on every tick of playback.
@MainActor
private final class ComposedCache {
    private struct Key: Equatable {
        let music: MusicSettings
        let clipLength: Double
        let version: Int
    }

    private var key: Key?
    private var cached: ExportComposer.Result?

    func value(music: MusicSettings, clipLength: Double, items: [ExportItem], version: Int) -> ExportComposer.Result {
        let key = Key(music: music, clipLength: clipLength, version: version)
        if key == self.key, let cached { return cached }
        let value = ExportComposer.compose(music: music, clipLength: clipLength, items: items, day: items.first?.day ?? .today)
        self.key = key
        cached = value
        return value
    }
}

private struct PlayerKey: Equatable {
    let music: MusicSettings.PlayerKey
    let clipLength: Double
    /// `ExportItemsCache.version`.
    let clips: Int
}

/// Small: a tap makes the preview large. Large: a tap anywhere makes it small, with the
/// button in its corner too.
private struct PreviewTapModifier: ViewModifier {
    @Binding var isLarge: Bool
    let large: Bool

    func body(content: Content) -> some View {
        if large {
            content
                .shrinksOnTap($isLarge)
                .accessibilityElement(children: .contain)
        } else {
            content
                .contentShape(.rect)
                .onTapGesture { withAnimation(.snappy) { isLarge = true } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Clip Preview")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Makes the preview larger.")
        }
    }
}
