import ClipCore
import SwiftData
import SwiftUI

/// Pick a range, clip length, shape and framing, then render one video.
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Entry.day) private var entries: [Entry]
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = FilmingPreference.horizontal.rawValue

    @State private var rangeKind: ExportRange.Kind = .month
    /// Where the range starts. Until the user picks a day, the start of the last full
    /// week, month or year, following the range chosen.
    @State private var anchorDate = Self.defaultStart(for: .month) ?? .now
    @State private var customEndDate = Date.now
    /// Exact, and shared with the music screen's slider.
    @AppStorage(AppSettings.exportClipLength) private var clipLength = 1.0
    @AppStorage(AppSettings.musicSettings) private var musicData = Data()
    /// Nil until the user picks one, so the default follows the filming preference.
    @State private var chosenRatio: ExportRatio?
    @State private var framing: Framing = .fill
    @State private var phase: Phase = .idle
    @State private var exportTask: Task<Void, Never>?
    @State private var playback = PreviewPlayback()
    @AppStorage(AppSettings.timestampYear) private var showsYear = true
    @AppStorage(AppSettings.timestampMonth) private var showsMonth = true
    @AppStorage(AppSettings.timestampShown) private var showsTimestamp = true
    @AppStorage(AppSettings.timestampPosition) private var positionRaw = TimestampSettings.Position.bottomLeft.rawValue
    @AppStorage(AppSettings.timestampStyle) private var styleRaw = TimestampSettings.DateStyle.short.rawValue
    /// How long the shortest video or Live Photo in the range moves for, to warn when
    /// the chosen length is longer.
    @State private var shortestDuration: Double?
    @State private var savedToPhotos = false
    @State private var isShowingMusic = false

    private enum Phase: Equatable {
        case idle
        case exporting(Double)
        case finished(URL)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                exportSection
                rangeSection
                musicSection
                clipLengthSection
                shapeSections
                framingSection
                timestampSection
            }
            // Pinned above the form, so every change can be seen while scrolling the options.
            .safeAreaInset(edge: .top, spacing: 0) {
                ExportPreview(
                    playback: playback,
                    isEmpty: items.isEmpty,
                    ratio: ratio,
                    framing: framing,
                    timestampPosition: timestamp.position
                ) { day in
                    Caption(day: day, settings: timestamp)
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottomLeading) {
                    // The player loads each clip as it goes, which the export doesn't.
                    Text("Preview only: buffering won't appear in the export.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .alignmentGuide(.bottom) { $0[.top] - 4 }
                }
                .padding(.bottom, 18)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(theme.canvas)
            }
            .canvasFormBackground()
            .navigationDestination(isPresented: $isShowingMusic) {
                AddMusicView(music: musicBinding, clipLength: $clipLength, items: items, settings: settings)
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        exportTask?.cancel()
                        dismiss()
                    }
                }
            }
            // Restarts when the range's clips, their rotation or the clip length change.
            // Shape, framing and the date are applied as it draws, so they don't.
            .task(id: PreviewKey(clips: items.map { "\($0.mediaPath)#\($0.quarterTurns)#\($0.sound.effective)" }, clipLength: settings.clipLength, isAnimated: !reduceMotion, clipSound: music.clipSound)) {
                await playback.run(items, clipLength: settings.clipLength, isAnimated: !reduceMotion, clipSound: music.clipSound)
            }
            .task(id: items.map(\.mediaPath)) { await loadShortestDuration() }
            // A length saved before a tempo was set, or from an older version, lands on
            // the slider's steps.
            .onAppear { clipLength = Tempo.snapped(clipLength, bpm: music.effectiveBPM) }
            .onChange(of: settings) { resetResult() }
            .onChange(of: range) { resetResult() }
            .onChange(of: timestamp) { resetResult() }
            // A light tick for each choice. The slider ticks once per tenth of a second,
            // as its value only changes in whole steps.
            .sensoryFeedback(.selection, trigger: rangeKind)
            .sensoryFeedback(.selection, trigger: ratio)
            .sensoryFeedback(.selection, trigger: framing)
            .sensoryFeedback(.selection, trigger: timestamp)
            #if DEBUG
            // Testing aids: `-runExport YES` starts the export as soon as the screen opens.
            .task {
                // `-clipLength 2.5` sets the slider.
                let length = UserDefaults.standard.double(forKey: "clipLength")
                if length > 0 { clipLength = ExportSettings.normalisedClipLength(length) }
                // `-exportStart yyyy-MM-dd` starts the range there.
                if let start = UserDefaults.standard.string(forKey: "exportStart").flatMap(DayKey.init) {
                    anchorDate = start.startDate(in: .current)
                }
                // `-importSong /path/to/file` adds that song; `-songBPM 120` sets its tempo;
                // `-openMusic YES` opens the music screen.
                if let path = UserDefaults.standard.string(forKey: "importSong"),
                   let song = try? await MusicLibrary.importSong(from: URL(fileURLWithPath: path)) {
                    var updated = music
                    if let old = updated.song { MusicLibrary.remove(old) }
                    updated.setSong(song)
                    let bpm = UserDefaults.standard.double(forKey: "songBPM")
                    if bpm > 0 { updated.bpm = bpm }
                    musicBinding.wrappedValue = updated
                    clipLength = Tempo.snapped(clipLength, bpm: updated.effectiveBPM)
                }
                if UserDefaults.standard.bool(forKey: "openMusic") { isShowingMusic = true }
                if UserDefaults.standard.bool(forKey: "runExport") { startExport() }
            }
            #endif
        }
    }

    // MARK: - Sections

    private var rangeSection: some View {
        Section {
            Picker("Range", selection: $rangeKind) {
                Text("Week").tag(ExportRange.Kind.week)
                Text("Month").tag(ExportRange.Kind.month)
                Text("Year").tag(ExportRange.Kind.year)
                Text("Custom").tag(ExportRange.Kind.custom)
            }
            .pickerStyle(.segmented)
            .onChange(of: rangeKind) { _, kind in
                if let start = Self.defaultStart(for: kind) { anchorDate = start }
            }

            if rangeKind == .custom {
                DatePicker("From", selection: $anchorDate, in: ...Date.now, displayedComponents: .date)
                DatePicker("To", selection: $customEndDate, in: ...Date.now, displayedComponents: .date)
            } else {
                DatePicker("Starting", selection: $anchorDate, in: ...Date.now, displayedComponents: .date)
            }
        } header: {
            Text("Range")
        } footer: {
            Text(summary)
        }
    }

    private var musicSection: some View {
        Section {
            Button {
                isShowingMusic = true
            } label: {
                if let song = music.song {
                    LabeledContent {
                        if let bpm = music.effectiveBPM {
                            Text("\(bpm.formatted(.number.precision(.fractionLength(0...1)))) BPM")
                        }
                    } label: {
                        Label(song.displayTitle, systemImage: "music.note")
                    }
                } else {
                    Label("Add Music", systemImage: "music.note")
                }
            }
            .foregroundStyle(.primary)
        } header: {
            Text("Music")
        }
    }

    private var clipLengthSection: some View {
        Section {
            ClipLengthControl(clipLength: $clipLength, bpm: music.effectiveBPM)
        } header: {
            Text("Length of Each Clip")
        } footer: {
            if let shortestDuration,
               ExportTiming.freezesAtEnd(clipLength: settings.clipLength, sourceDuration: shortestDuration) {
                Label(
                    "Some clips are shorter than this, so they'll freeze on their last frame until it's time for the next. The shortest is \(Self.lengthText(shortestDuration)).",
                    systemImage: "exclamationmark.triangle"
                )
            } else {
                Text("Each clip uses its middle part.")
            }
        }
    }

    private static func lengthText(_ seconds: Double) -> String {
        ClipLengthControl.seconds(seconds, digits: 1)
    }

    /// Saved as JSON, so the song, tempo and track positions are kept between visits.
    private var music: MusicSettings {
        (try? JSONDecoder().decode(MusicSettings.self, from: musicData)) ?? MusicSettings()
    }

    private var musicBinding: Binding<MusicSettings> {
        Binding { music } set: { musicData = (try? JSONEncoder().encode($0)) ?? Data() }
    }

    /// The sound and timing the export uses, from the music settings.
    private var soundPlan: SoundPlan {
        let music = music
        var plan = SoundPlan(clipsStart: music.clipsStart, clipSound: music.clipSound, endPadding: music.endPadding)
        if let song = music.song, let url = try? MusicLibrary.url(for: song) {
            plan.music = MusicPlacement(url: url, offset: music.songOffset, volume: Float(music.musicSound.effective))
        }
        return plan
    }

    @ViewBuilder
    private var shapeSections: some View {
        Section("Recommended") {
            ForEach(ExportRatio.recommended(for: preference), id: \.self) { option in
                ratioRow(option, note: nil)
            }
        }
        Section("Other Shapes") {
            ForEach(ExportRatio.others(for: preference), id: \.self) { option in
                ratioRow(option, note: String(localized: "Crops a lot"))
            }
        }
    }

    private func ratioRow(_ option: ExportRatio, note: String?) -> some View {
        Button {
            chosenRatio = option
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(.secondary, lineWidth: 1.5)
                    .aspectRatio(CGFloat(option.widthUnits) / CGFloat(option.heightUnits), contentMode: .fit)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.rawValue).foregroundStyle(.primary)
                    if let note {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if option == ratio {
                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                }
            }
        }
        .accessibilityAddTraits(option == ratio ? .isSelected : [])
    }

    private var framingSection: some View {
        Section {
            Picker("Framing", selection: $framing) {
                Text("Fit").tag(Framing.fit)
                Text("Fill").tag(Framing.fill)
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Framing")
        } footer: {
            switch framing {
            case .fit: Text("Shows each whole clip, with a blurred background where it doesn't fill the shape.")
            case .fill: Text("Fills the shape, cropping the edges of clips that don't match it.")
            }
        }
    }

    private var timestampSection: some View {
        Section {
            Toggle("Show Timestamp", isOn: $showsTimestamp)
            Group {
                Toggle("Month", isOn: $showsMonth)
                // The year needs the month: a year over a bare day number reads oddly.
                Toggle("Year", isOn: Binding(get: { timestamp.includesYear }, set: { showsYear = $0 }))
                    .disabled(!showsMonth)
                Picker("Date Style", selection: $styleRaw) {
                    ForEach(TimestampSettings.DateStyle.allCases, id: \.self) { style in
                        Text(dateExample(style)).tag(style.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Position", selection: $positionRaw) {
                Text("Top Left").tag(TimestampSettings.Position.topLeft.rawValue)
                Text("Top Right").tag(TimestampSettings.Position.topRight.rawValue)
                Text("Bottom Left").tag(TimestampSettings.Position.bottomLeft.rawValue)
                Text("Bottom Right").tag(TimestampSettings.Position.bottomRight.rawValue)
                }
            }
            .disabled(!showsTimestamp)
        } header: {
            Text("Timestamp")
        } footer: {
            if !showsTimestamp {
                Text("No date is shown on the clips.")
            } else if timestamp.includesYear {
                Text("The year goes on top, with the date underneath.")
            }
        }
    }

    /// The date as each style would write it, for the first day in the range.
    private func dateExample(_ style: TimestampSettings.DateStyle) -> String {
        var example = timestamp
        example.style = style
        example.isShown = true
        return example.dateLine(for: range.start) ?? ""
    }

    @ViewBuilder
    private var exportSection: some View {
        Section {
            switch phase {
            case .idle, .failed:
                Button {
                    startExport()
                } label: {
                    Label("Export Video", systemImage: "film.stack")
                        .frame(maxWidth: .infinity)
                }
                .disabled(items.isEmpty)
            case .exporting(let progress):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: progress) {
                        Text("Exporting \(items.count) clips…")
                    }
                    Button("Cancel", role: .cancel) { exportTask?.cancel() }
                }
            case .finished(let url):
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Button {
                    Task { await save(url) }
                } label: {
                    Label(savedToPhotos ? "Saved to Photos" : "Save to Photos",
                          systemImage: savedToPhotos ? "checkmark.circle.fill" : "square.and.arrow.down")
                }
                .disabled(savedToPhotos)
            }
        } footer: {
            switch phase {
            case .failed(let message): Text(message)
            case .exporting: BackgroundWorkHint()
            case .idle, .finished: EmptyView()
            }
        }
    }

    // MARK: - State

    private var preference: FilmingPreference { FilmingPreference(rawValue: preferenceRaw) ?? .horizontal }
    private var ratio: ExportRatio { chosenRatio ?? ExportRatio.defaultRatio(for: preference) }
    /// Built from the slider's value, which `ExportSettings` snaps to a tenth of a second.
    private var settings: ExportSettings {
        var settings = ExportSettings(clipLength: clipLength, ratio: ratio, framing: framing)
        settings.timestampPosition = timestamp.position
        return settings
    }

    private var timestamp: TimestampSettings {
        TimestampSettings(
            isShown: showsTimestamp,
            showsYear: showsYear,
            showsMonth: showsMonth,

            position: TimestampSettings.Position(rawValue: positionRaw) ?? .bottomLeft,
            style: TimestampSettings.DateStyle(rawValue: styleRaw) ?? .short
        )
    }

    private var range: ExportRange {
        ExportRange.make(
            rangeKind,
            starting: DayKey(date: anchorDate, timeZone: .current),
            customEnd: DayKey(date: customEndDate, timeZone: .current),
            today: DayKey.today
        )
    }

    private static func defaultStart(for kind: ExportRange.Kind) -> Date? {
        ExportRange.defaultStart(for: kind, today: DayKey.today, firstWeekday: Calendar.current.firstWeekday)?
            .startDate(in: .current)
    }

    private var items: [ExportItem] {
        let range = range
        // One clip per day, even if sync has briefly left two for a day.
        return entries.onePerDay().values.sorted { $0.day < $1.day }.compactMap { entry in
            guard let day = entry.dayKey, range.contains(day),
                  let mediaURL = try? MediaStore.url(for: entry.mediaPath) else { return nil }
            return ExportItem(
                day: day,
                kind: entry.kind,
                mediaPath: entry.mediaPath,
                mediaURL: mediaURL,
                pairedVideoURL: entry.pairedVideoPath.flatMap { try? MediaStore.url(for: $0) },
                quarterTurns: entry.quarterTurns,
                sound: entry.soundLevel,
                hasAudio: entry.hasAudio != false
            )
        }
    }

    private var summary: String {
        let range = range
        let dates = "\(range.start.startDate(in: .current).formatted(date: .abbreviated, time: .omitted)) – \(range.end.startDate(in: .current).formatted(date: .abbreviated, time: .omitted))"
        let count = items.count
        // Exact: every clip takes the chosen length, short ones holding their last frame,
        // after any black before the clips start.
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: settings.clipLength, clipCount: count)
        let seconds = Duration.seconds(count == 0 ? 0 : timeline.duration + music.endPadding)
        return String(localized: "\(dates). \(count) clips, \(seconds.formatted(.time(pattern: .minuteSecond))).")
    }

    private func resetResult() {
        guard case .exporting = phase else {
            phase = .idle
            savedToPhotos = false
            return
        }
    }

    private func startExport() {
        // Dates are worked out here rather than in `items`, which is read on every redraw.
        let timestamp = timestamp
        let items = items.map { item in
            var item = item
            item.caption = Caption(day: item.day, settings: timestamp)
            return item
        }
        let settings = settings
        let sound = soundPlan
        savedToPhotos = false
        phase = .exporting(0)
        let endBackgroundWork = BackgroundWork.begin("Export")
        exportTask = Task {
            defer { endBackgroundWork() }
            do {
                let url = try await ExportService.export(items, settings: settings, sound: sound) { progress in
                    if case .exporting = phase { phase = .exporting(progress) }
                }
                phase = .finished(url)
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func save(_ url: URL) async {
        do {
            try await PhotoLibraryService.save(kind: .video, mediaURL: url, pairedVideoURL: nil)
            savedToPhotos = true
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func loadShortestDuration() async {
        var shortest: Double?
        for item in items {
            guard !Task.isCancelled else { return }
            if let duration = await ExportService.movingDuration(of: item), duration > 0 {
                shortest = min(shortest ?? duration, duration)
            }
        }
        shortestDuration = shortest
    }
}

private struct PreviewKey: Equatable {
    let clips: [String]
    let clipLength: Double
    let isAnimated: Bool
    let clipSound: SoundLevel
}
