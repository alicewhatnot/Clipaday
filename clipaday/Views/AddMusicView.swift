import ClipCore
import SwiftUI
import UniformTypeIdentifiers

/// Adds a song to an export, with its tempo so clips can change on the beat, then lines
/// the song and clips up on a timeline. Opened from the export screen.
struct AddMusicView: View {
    @Binding var music: MusicSettings
    /// Shared with the export screen's slider.
    @Binding var clipLength: Double
    let items: [ExportItem]
    let settings: ExportSettings

    @State private var isChoosingFile = false
    @State private var isImporting = false
    @State private var importError: String?
    @State private var bpmText = ""
    @State private var bpmError: String?
    @State private var isShowingBPMHelp = false
    @State private var lookupURL: URL?
    /// A short note when the clip length moved to fit a new tempo.
    @State private var lengthNotice: String?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var isEditingBPM: Bool

    @State private var player = TimelinePlayer()
    @State private var waveform: Waveform?
    @State private var viewport = TimelineViewport(total: 1)
    @State private var isFollowing = true
    /// Set by "Start clips here" while playing: zooms in on the new start once it stops.
    @State private var zoomsWhenStopped = false
    @State private var snapCount = 0
    @State private var clipSoundAtDragStart: Double?
    @State private var musicSoundAtDragStart: Double?
    /// The clip preview opens large; it can be made small to give the timeline room.
    @State private var isPreviewLarge = true
    @Environment(\.appTheme) private var theme

    var body: some View {
        Form {
            songSection
            if music.song != nil {
                bpmSection
                Section {
                    ClipLengthControl(clipLength: $clipLength, bpm: music.effectiveBPM)
                } header: {
                    Text("Length of Each Clip")
                } footer: {
                    if let lengthNotice {
                        Text(lengthNotice).transition(.opacity)
                    } else if music.effectiveBPM != nil {
                        Text("Every clip lasts this many beats.")
                    }
                }
                soundLevelsSection
            }
        }
        // Pinned above the form, like the export preview, so the timeline stays in view.
        .safeAreaInset(edge: .top, spacing: 0) {
            if music.song != nil {
                timelinePanel
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(theme.canvas)
            }
        }
        .canvasFormBackground()
        .navigationTitle("Music")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): Task { await importSong(url) }
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .sheet(item: $lookupURL) { url in
            SafariView(url: url).ignoresSafeArea()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { isEditingBPM = false }
            }
        }
        .onAppear {
            bpmText = Self.bpmString(music.bpm)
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
        .task(id: PlayerKey(
            clipLength: clipLength, clipSound: music.clipSound, musicSound: music.musicSound, song: music.song?.path,
            clips: items.map { "\($0.mediaPath)#\($0.sound.effective)" }
        )) {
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
        // presses Start Clips Here 1.3 s into playback; `-musicZoom 4` zooms in;
        // `-songOffset " -2.5"` places the song (the space stops it reading as a flag);
        // `-endPadding 2` ends the video 2 s after the last clip; `-smallPreview YES`.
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
        .onChange(of: isEditingBPM) { _, editing in
            if !editing { commitBPM() }
        }
        .animation(.snappy, value: lengthNotice)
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
                player: player, viewport: $viewport, isFollowing: $isFollowing
            ) { shift in
                reloadPlayer(shift: shift)
            }

            TimelineOverview(layout: layout, time: player.time, viewport: $viewport, isFollowing: $isFollowing) { factor in
                zoom(by: factor)
            }

            HStack(spacing: 8) {
                Button {
                    startClipsHere()
                } label: {
                    Label("Start Clips Here", systemImage: "arrow.right.to.line")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint("Moves the start of the clips to the playhead.")
                Button("−0.01s") { nudge(-0.01) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Move clips earlier by a hundredth of a second")
                Button("+0.01s") { nudge(0.01) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Move clips later by a hundredth of a second")
            }
            .font(.subheadline.monospacedDigit())

            VStack(alignment: .leading, spacing: 2) {
                Text(music.effectiveBPM == nil
                     ? "Tip: starting on a strong beat works best."
                     : "Tip: starting on a strong beat works best. The rest of your clips will then follow the beat.")
                Text("Drag End to let the music carry on after the last clip.")
                if let end = layout.musicEndsEarly {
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

    /// The clip at the playhead, in the export's shape; black before and after the clips.
    /// Large, it has a button to make it small; small, tapping it makes it large again.
    private func posterView(large: Bool) -> some View {
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: clipLength, clipCount: items.count)
        let index = timeline.clipIndex(at: player.time)
        return Color.black
            .aspectRatio(CGFloat(settings.ratio.widthUnits) / CGFloat(settings.ratio.heightUnits), contentMode: .fit)
            .overlay {
                if let index, let image = player.poster(for: index, in: items) {
                    QuarterTurned(quarterTurns: items[index].quarterTurns) {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
            }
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
            .frame(maxWidth: large ? .infinity : nil, maxHeight: large ? 240 : 56)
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
    /// end so the video's edges are easy to see and the End can be dragged later.
    private func updateViewportBounds() {
        let project = layout.projectRange
        // About 8% each side: room for the End tab when everything is shown.
        let margin = max(0.3, (project.upperBound - project.lowerBound) * 0.08)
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

    /// The clips start at the playhead, on a strong beat if one is very close. Works while
    /// playing, so it can be pressed on the moment.
    private func startClipsHere() {
        var target = player.time
        if let waveform, let peak = waveform.strongPeak(near: target - music.songOffset, tolerance: 0.08) {
            target = peak + music.songOffset
            snapCount += 1
        }
        var layout = layout
        layout.clipsStart = max(0, target)
        let shift = layout.closeGap()
        layout.apply(to: &music)
        reloadPlayer(shift: shift)
        if player.isPlaying {
            zoomsWhenStopped = true
        } else {
            withAnimation(.snappy) { viewport.show(music.clipsStart, visible: 3) }
        }
    }

    private func nudge(_ delta: Double) {
        var layout = layout
        layout.nudgeClips(by: delta)
        layout.apply(to: &music)
        reloadPlayer(shift: 0)
    }

    // MARK: - Sound levels

    /// How loud the clips' own sound and the song are in this video. The clips' level
    /// multiplies each clip's level from its day page, without changing it.
    private var soundLevelsSection: some View {
        Section {
            levelRow("Clips", level: $music.clipSound, dragStart: $clipSoundAtDragStart)
            if music.song != nil {
                levelRow("Music", level: $music.musicSound, dragStart: $musicSoundAtDragStart)
            }
        } header: {
            Text("Sound Levels")
        } footer: {
            Text("A clip muted on its day stays muted.")
        }
    }

    private func levelRow(_ title: LocalizedStringKey, level: Binding<SoundLevel>, dragStart: Binding<Double?>) -> some View {
        let percent = level.wrappedValue.effective.formatted(.percent.precision(.fractionLength(0)))
        return HStack(spacing: 12) {
            Button(level.wrappedValue.isMuted ? "Unmute" : "Mute",
                   systemImage: level.wrappedValue.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                level.wrappedValue.toggleMute()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 28)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityLabel(Text(level.wrappedValue.isMuted ? "Unmute \(Text(title))" : "Mute \(Text(title))"))
            Text(title)
                .frame(width: 52, alignment: .leading)
            Slider(value: Binding(
                get: { level.wrappedValue.effective },
                set: { level.wrappedValue.slide(to: $0, restoring: dragStart.wrappedValue ?? level.wrappedValue.volume) }
            ), in: 0...1) { editing in
                dragStart.wrappedValue = editing ? level.wrappedValue.volume : nil
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(percent)
            Text(percent)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: level.wrappedValue.isMuted)
    }

    // MARK: - Song

    private var songSection: some View {
        Section {
            if let song = music.song {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.displayTitle).font(.headline)
                    if let artist = song.artist {
                        Text(artist).foregroundStyle(.secondary)
                    }
                    Text(Duration.seconds(song.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                Button("Replace Song", systemImage: "arrow.triangle.2.circlepath") { isChoosingFile = true }
                    .disabled(isImporting)
                Button("Remove Song", systemImage: "trash", role: .destructive) { removeSong() }
                    .disabled(isImporting)
            } else {
                Button {
                    isChoosingFile = true
                } label: {
                    Label("Add Your Own Song", systemImage: "music.note.list")
                }
                .disabled(isImporting)
            }
            if isImporting {
                HStack {
                    ProgressView()
                    Text("Adding song…").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Song")
        } footer: {
            if let importError {
                Text(importError)
            } else if music.song == nil {
                Text("Choose an audio file you own, such as an MP3 or M4A, from Files. Songs from Apple Music can't be used.")
            }
        }
    }

    private func importSong(_ url: URL) async {
        isImporting = true
        importError = nil
        defer { isImporting = false }
        do {
            let song = try await MusicLibrary.importSong(from: url)
            if let old = music.song { MusicLibrary.remove(old) }
            music.setSong(song)
            bpmText = ""
            bpmError = nil
            // A tempo from the old song no longer applies, so lengths go back to tenths.
            clipLength = Tempo.snapped(clipLength, bpm: music.effectiveBPM)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func removeSong() {
        if let song = music.song { MusicLibrary.remove(song) }
        let hadTempo = music.effectiveBPM != nil
        music.removeSong()
        bpmText = ""
        bpmError = nil
        if hadTempo { applyTempoChange(to: nil) }
    }

    // MARK: - Tempo

    private var bpmSection: some View {
        Section {
            HStack {
                Text("BPM")
                Button("What is BPM?", systemImage: "questionmark.circle") { isShowingBPMHelp = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .popover(isPresented: $isShowingBPMHelp) { bpmHelp }
                TextField("Optional", text: $bpmText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($isEditingBPM)
                    .onSubmit(commitBPM)
                    .accessibilityLabel("Beats per minute")
            }
        } header: {
            Text("Tempo")
        } footer: {
            if let bpmError {
                Text(bpmError)
            } else if music.effectiveBPM != nil {
                Text("Clips change in time with the music.")
            } else {
                Text("Add the song's tempo so clips can change on the beat.")
            }
        }
    }

    private var bpmHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BPM is beats per minute, the speed of the song. Add it and your clips can change in time with the music.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Look up this song's BPM", systemImage: "safari") {
                isShowingBPMHelp = false
                lookupURL = searchURL
            }
            .disabled(searchURL == nil)
        }
        .padding()
        .frame(idealWidth: 300)
        .presentationCompactAdaptation(.popover)
    }

    /// A web search for the song's tempo, by title and artist or its tidied file name.
    private var searchURL: URL? {
        guard let query = music.song?.bpmSearchQuery else { return nil }
        var components = URLComponents(string: "https://duckduckgo.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        return components?.url
    }

    private func commitBPM() {
        let trimmed = bpmText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            bpmError = nil
            guard music.bpm != nil else { return }
            music.bpm = nil
            applyTempoChange(to: music.effectiveBPM)
            return
        }
        guard let bpm = Tempo.parseBPM(trimmed) else {
            bpmError = String(localized: "Enter a tempo between 20 and 300 BPM.")
            return
        }
        bpmError = nil
        bpmText = Self.bpmString(bpm)
        guard bpm != music.bpm else { return }
        music.bpm = bpm
        applyTempoChange(to: bpm)
    }

    /// Moves the clip length onto the new tempo's beats, or back to tenths without one,
    /// and briefly says so.
    private func applyTempoChange(to bpm: Double?) {
        let snapped = Tempo.snapped(clipLength, bpm: bpm)
        let moved = abs(snapped - clipLength) > 0.0005
        clipLength = snapped
        let text = ClipLengthControl.text(snapped, bpm: bpm)
        let notice = bpm == nil
            ? String(localized: "Clip length rounded to \(text).")
            : (moved ? String(localized: "Clip length moved to \(text) to fit the beat.") : String(localized: "Clip length is \(text), on the beat."))
        noticeTask?.cancel()
        lengthNotice = notice
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            lengthNotice = nil
        }
    }

    private static func bpmString(_ bpm: Double?) -> String {
        bpm?.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) ?? ""
    }
}

private struct PlayerKey: Equatable {
    let clipLength: Double
    let clipSound: SoundLevel
    let musicSound: SoundLevel
    let song: String?
    let clips: [String]
}
