import MainFrame
import StoreKit
import SwiftData
import SwiftUI

/// The editors the export screen's rows open. Each has Done, which keeps its changes and
/// goes back to where it was opened from (the export screen, or the Timeline), and Back,
/// which goes back without them.
enum ExportEditor: Hashable {
    case shape, music, date, opening, ending, timeline

    var title: LocalizedStringKey {
        switch self {
        case .shape: "Shape"
        case .music: "Music"
        case .date: "Date on Clips"
        case .opening: "Opening"
        case .ending: "Ending"
        case .timeline: "Timeline"
        }
    }
}

/// One screen to export a period of clips as a video. Every row shows its current value;
/// the ones that need room open an editor. The Export button is always on screen and works
/// straight away with the defaults.
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Entry.day) private var entries: [Entry]
    @State private var itemsCache = ExportItemsCache()
    @Environment(\.requestReview) private var requestReview
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = FilmingPreference.horizontal.rawValue

    @State private var path: [ExportEditor] = []
    /// The Timeline's mode: in Simple, Done warns when the music stops before the video.
    @AppStorage(AppSettings.timelineSimple) private var isTimelineSimple = false
    @State private var isConfirmingMusicEnd = false
    /// Export Video, when the music stops before the video: asks first, offering to loop it.
    @State private var isConfirmingShortExport = false
    /// What everything was when each open editor was opened, so Back can put it back.
    @State private var snapshots: [EditorSnapshot] = []
    @State private var isConfirmingStop = false
    @State private var isConfirmingLeave = false
    @State private var isConfirmingDiscard = false
    /// Set when Back restores the clip length, so the restored timeline isn't adjusted
    /// for the change a second time.
    @State private var isRestoringClipLength = false
    @State private var rangeKind: ExportRange.Kind = AppSettings.defaultExportPeriod
    /// Where the range starts. Until the user picks a day, the start of the last full
    /// week, month or year, following the range chosen.
    @State private var anchorDate = Self.defaultStart(for: AppSettings.defaultExportPeriod) ?? .now
    @State private var customEndDate = Date.now
    // Remembered for the next export: everything but the start date, and once it's been
    // exported, the song and timeline.
    @AppStorage(AppSettings.exportPeriod) private var periodRaw = AppSettings.defaultExportPeriod.rawValue
    /// Set when Export Video finds Plus features in use, to ask in a centred alert.
    @State private var plusAsk: [PlusFeature]?
    @AppStorage(AppSettings.exportDraft) private var draftData = Data()
    @AppStorage(AppSettings.exportStartDay) private var startDayRaw = ""
    @AppStorage(AppSettings.exportCustomEndDay) private var customEndDayRaw = ""
    /// Exact, and shared with the Timeline editor's slider.
    @AppStorage(AppSettings.exportClipLength) private var clipLength = ExportSettings.defaultClipLength
    /// Empty until the user picks one, so the default follows the filming preference.
    @AppStorage(AppSettings.exportRatio) private var ratioRaw = ""
    @AppStorage(AppSettings.exportFraming) private var framingRaw = Framing.fill.rawValue
    @AppStorage(AppSettings.exportClipSound) private var clipSoundData = Data()
    /// The song, tempo, track positions, Opening, Ending and sound levels, saved as the
    /// draft (`AppSettings.exportDraft`) as they change.
    @State private var music = MusicSettings()
    @State private var hasLoadedDraft = false
    /// Once a video is made, the saved draft drops its song and timeline.
    /// Said once when Export opens and a song or picture it used has gone.
    @State private var missingFilesMessage: String?
    /// Small by default, to leave room for the rows; it can be made large.
    // Debug: `-exportPreviewLarge YES` opens with the preview large.
    @State private var isPreviewLarge = UserDefaults.standard.bool(forKey: "exportPreviewLarge")
    @State private var phase: Phase = .idle
    @State private var exportTask: Task<Void, Never>?
    @AppStorage(AppSettings.exportUnfinished) private var isExportUnfinished = false
    @State private var playback = PreviewPlayback()
    @AppStorage(AppSettings.timestampYear) private var showsYear = true
    @AppStorage(AppSettings.timestampMonth) private var showsMonth = true
    @AppStorage(AppSettings.timestampShown) private var showsTimestamp = AppSettings.defaultShowsTimestamp
    @AppStorage(AppSettings.timestampPosition) private var positionRaw = TimestampSettings.Position.bottomLeft.rawValue
    @AppStorage(AppSettings.timestampStyle) private var styleRaw = TimestampSettings.DateStyle.short.rawValue
    @AppStorage(AppSettings.timestampFont) private var timestampFontRaw = TextFont.system.rawValue
    @AppStorage(AppSettings.fontForAllText) private var isFontForAllText = false
    /// How long the shortest video or Live Photo in the range moves for, to warn when
    /// the chosen length is longer.
    @State private var shortestDuration: Double?
    @State private var savedToPhotos = false
    @State private var isConfirmingReset = false
    /// From the last export, such as a background that couldn't be read.
    @State private var exportNotes: [String] = []

    #if DEBUG
    private static let opensScrolledDown = UserDefaults.standard.bool(forKey: "exportScrolledDown")
    private static let opensAtTimeline = UserDefaults.standard.bool(forKey: "exportScrolledToTimeline")
    #else
    private static let opensScrolledDown = false
    private static let opensAtTimeline = false
    #endif

    private enum Phase: Equatable {
        case idle
        case exporting(Double)
        case finished(URL)
        case failed(String)
    }

    var body: some View {
        // Once per redraw: a comparison when nothing changed (see `ExportItemsCache`).
        let _ = itemsCache.refresh(entries: entries, range: range)
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
            Form {
                periodSection
                Section {
                    shapeRow
                    dateRow
                }
                // Near the top: it's where the video's shape in time is set.
                Section {
                    timelineRow.id("timeline")
                } header: {
                    // Said above the Timeline too, where it can be fixed.
                    if let note = musicEndsEarlyNote {
                        HStack(alignment: .center, spacing: 12) {
                            Label("\(note) You might want to loop the music.", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                            Spacer(minLength: 0)
                            Button("Loop Music", systemImage: "repeat") { music.loopsSong = true }
                                .buttonStyle(.bordered)
                                .font(.caption.weight(.medium))
                                .fixedSize()
                        }
                        .textCase(nil)
                    }
                } footer: {
                    Text("Line up Days with the music, and choose where the video starts and ends.")
                }
                // Clip length follows Music, because a tempo turns its steps into beats.
                Section {
                    musicRow
                    ClipLengthControl(clipLength: $clipLength, music: $music)
                } footer: {
                    clipLengthFooter
                }
                Section {
                    bookendRow(.opening)
                    bookendRow(.ending)
                } footer: {
                    Text("Add something before and after your clips, like a title.")
                }
                resetSection.id("reset")
            }
            // Debug: `-exportScrolledDown YES` opens scrolled to the bottom rows;
            // `-exportScrolledToTimeline YES` to the Timeline row.
            .task {
                guard Self.opensScrolledDown || Self.opensAtTimeline else { return }
                try? await Task.sleep(for: .seconds(1))
                if Self.opensAtTimeline {
                    proxy.scrollTo("timeline", anchor: .center)
                } else {
                    proxy.scrollTo("reset", anchor: .bottom)
                }
            }
            }
            // Pinned above the form, so every change can be seen while scrolling the options.
            // Pinned, so their text stops at the largest standard size: at accessibility
            // sizes they'd leave no room for the form, which grows in full.
            .safeAreaInset(edge: .top, spacing: 0) {
                previewPanel.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            // Always on screen, so the defaults are one tap away.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                exportBar.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .canvasFormBackground()
            .navigationDestination(for: ExportEditor.self) { editor in
                editorView(editor)
                    .navigationTitle(editor.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { editorToolbar(editor) }
                    // Its own Back, so leaving this way can ask before losing changes.
                    .navigationBarBackButtonHidden(true)
                    // Only the editor on top shows it, as the ones under it stay alive.
                    .alert("Discard Changes?", isPresented: Binding(
                        get: { isConfirmingDiscard && path.last == editor },
                        set: { isConfirmingDiscard = $0 }
                    )) {
                        Button("Discard", role: .destructive, action: discardEditor)
                        Button("Keep Editing", role: .cancel) {}
                    } message: {
                        Text("Going back undoes the changes made here. Tap Done to keep them.")
                    }
                    .alert("Music Ends Early", isPresented: Binding(
                        get: { isConfirmingMusicEnd && path.last == editor },
                        set: { isConfirmingMusicEnd = $0 }
                    )) {
                        Button("Loop Music") {
                            music.loopsSong = true
                            path.removeLast()
                        }
                        Button("Done") { path.removeLast() }
                        Button("Keep Editing", role: .cancel) {}
                    } message: {
                        Text(musicEndsEarlyNote ?? "")
                    }

            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        // Closing mid-export asks first, as the export would stop.
                        if isExporting { isConfirmingStop = true } else { dismiss() }
                    }
                }
            }
            .plusPrompt($plusAsk, isExport: true)
            .alert("Music Ends Early", isPresented: $isConfirmingShortExport) {
                Button("Loop Music and Export") {
                    music.loopsSong = true
                    startExport()
                }
                Button("Export Anyway") { startExport() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(musicEndsEarlyNote ?? "") You might want to loop the music so it covers the whole video.")
            }
            .alert("Some Files Are Missing", isPresented: Binding(
                get: { missingFilesMessage != nil },
                set: { if !$0 { missingFilesMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(missingFilesMessage ?? "")
            }
            .alert("Reset Export Settings?", isPresented: $isConfirmingReset) {
                Button("Reset", role: .destructive, action: resetToDefaults)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The period, shape, clip length and sound go back to their defaults, and music, the Opening and the Ending are removed.")
            }
            // Restarts when the range's clips, their rotation or the clip length change.
            // Shape, framing and the date are applied as it draws, so they don't.
            // Paused while an editor is open, so it never plays over the Timeline.
            // While paused the key is fixed, so dragging on the Timeline doesn't restart it.
            .task(id: path.isEmpty
                  ? PreviewKey(clips: itemsCache.version, clipLength: settings.clipLength, isAnimated: !reduceMotion, music: music, isPaused: false)
                  : PreviewKey.paused) {
                guard path.isEmpty else { return }
                await playback.run(items, clipLength: settings.clipLength, isAnimated: !reduceMotion, clipSound: music.clipSound, bookends: previewBookends, music: soundPlan.music)
            }
            .task(id: itemsCache.version) { await loadShortestDuration() }
            .onAppear(perform: startFresh)
            .onChange(of: settings) { resetResult() }
            .onChange(of: range) {
                resetResult()
                // Prefilled text follows the period; the user's own words never change.
                music.opening.applyOpeningDefaults(for: rangeKind, range: range)
            }
            // A default-length Opening stays four clips long.
            .onChange(of: path.count) { old, new in
                syncSnapshots()
                // Leaving for an editor mutes the preview, so coming back is never a surprise.
                if old == 0, new > 0 { playback.isMuted = true }
            }
            .onChange(of: settings.clipLength) { old, new in
                if isRestoringClipLength {
                    isRestoringClipLength = false
                    return
                }
                music.clipLengthChanged(from: old, to: new)
                saveDraft()
            }
            .onChange(of: timestamp) { resetResult() }
            .onChange(of: music) {
                resetResult()
                saveDraft()
            }
            .onChange(of: rangeKind) { _, kind in periodRaw = kind.rawValue }
            .onChange(of: anchorDate) { saveDates() }
            .onChange(of: customEndDate) { saveDates() }
            // A light tick for each choice. The slider ticks once per step, as its value
            // only changes in whole steps.
            .sensoryFeedback(.selection, trigger: rangeKind)
            .sensoryFeedback(.selection, trigger: ratio)
            .sensoryFeedback(.selection, trigger: framing)
            .sensoryFeedback(.selection, trigger: timestamp)
            #if DEBUG
            .task { await runDebugArguments() }
            #endif
        }
        // Swiping Export away mid-export, or with an editor's changes not yet kept, asks first.
        .confirmsDismissal(when: isExporting || editorHasChanges) {
            if isExporting { isConfirmingStop = true } else { isConfirmingLeave = true }
        }
        .alert("Stop Exporting?", isPresented: $isConfirmingStop) {
            Button("Stop and Close", role: .destructive) {
                exportTask?.cancel()
                dismiss()
            }
            Button("Keep Exporting", role: .cancel) {}
        } message: {
            Text("The clips rendered so far are kept, so you can carry on exporting later.")
        }
        .alert("Keep Your Changes?", isPresented: $isConfirmingLeave) {
            Button("Keep Changes") { dismiss() }
            Button("Discard Changes", role: .destructive) {
                if let saved = snapshots.first { restore(saved) }
                dismiss()
            }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("You're leaving Export with changes that haven't been kept with Done yet.")
        }
    }

    private var isExporting: Bool {
        if case .exporting = phase { true } else { false }
    }

    /// Whether an open editor has changes not yet kept with Done or undone with Back.
    private var editorHasChanges: Bool {
        guard !path.isEmpty, let first = snapshots.first else { return false }
        return first != snapshot
    }

    // MARK: - Preview and Export

    /// Small beside the video's length, with a button to make it large; large, a tap
    /// anywhere makes it small again. The mute button silences the clips and song.
    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isPreviewLarge {
                preview(maxHeight: 280)
                    .frame(maxWidth: .infinity)
                    .shrinksOnTap($isPreviewLarge)
                HStack(alignment: .center) {
                    previewDetails
                    Spacer()
                    muteButton
                }
            } else {
                HStack(spacing: 12) {
                    preview(maxHeight: 96)
                        .contentShape(.rect)
                        .onTapGesture { withAnimation(.snappy) { isPreviewLarge = true } }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Makes the preview larger.")
                    // The two buttons stacked, leaving the details centred in the rest.
                    VStack(spacing: 10) {
                        PreviewSizeButton(isLarge: $isPreviewLarge)
                        muteButton
                    }
                    previewDetails
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(theme.canvas)
    }

    private func preview(maxHeight: CGFloat) -> some View {
        ExportPreview(
            playback: playback,
            isEmpty: items.isEmpty,
            ratio: ratio,
            framing: framing,
            timestampPosition: timestamp.position,
            timestampFont: timestamp.font,
            maxHeight: maxHeight
        ) { day in
            Caption(day: day, settings: timestamp)
        }
        .clipShape(.rect(cornerRadius: isPreviewLarge ? 10 : 6))
    }

    private var previewDetails: some View {
        VStack(alignment: isPreviewLarge ? .leading : .center, spacing: 2) {
            Text("\(Self.durationText(videoDuration)) · ^[\(items.count) clip](inflect: true)")
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityLabel("Video length \(Self.durationText(videoDuration)), ^[\(items.count) clip](inflect: true)")
            // The player loads each clip as it goes, which the export doesn't.
            if !items.isEmpty {
                Text("Buffering won't appear in the export.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var muteButton: some View {
        Button(playback.isMuted ? "Unmute Preview" : "Mute Preview",
               systemImage: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
            playback.isMuted.toggle()
            // Sound the user asked for plays even with the silent switch on.
            if !playback.isMuted { AudioSessionService.useForPlayback() }
        }
        .labelStyle(.iconOnly)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.tint)
        .frame(width: 32, height: 32)
        // The same round button as the size button beside the small preview.
        .background(.tint.opacity(0.15), in: .circle)
        .contentShape(.circle)
        .buttonStyle(.plain)
        .contentTransition(.symbolEffect(.replace))
        .sensoryFeedback(.selection, trigger: playback.isMuted)
        .disabled(items.isEmpty)
    }

    @ViewBuilder
    private var exportBar: some View {
        VStack(spacing: 8) {
            switch phase {
            case .idle, .failed:
                if case .failed(let message) = phase {
                    Text(message).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !plusFeaturesInUse.isEmpty {
                    Label("Previewing Plus: \(plusFeaturesInUse.map(\.phrase).formatted(.list(type: .and))).", systemImage: PlusMark.symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    // Plus features can be tried freely; exporting with them asks.
                    if !plusFeaturesInUse.isEmpty {
                        plusAsk = plusFeaturesInUse
                    // A song that stops early is easy to miss without opening the
                    // Timeline, so it's said once more before exporting.
                    } else if musicEndsEarlyNote != nil {
                        isConfirmingShortExport = true
                    } else {
                        startExport()
                    }
                } label: {
                    Label(isExportUnfinished ? "Carry On Exporting" : "Export Video", systemImage: "film.stack")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(items.isEmpty)
                (Text(isExportUnfinished
                     ? "Your last export didn't finish. The clips it rendered are kept, so it carries on from there."
                     : "Everything here is saved as you go, so you can leave and finish later.")
                    + Text(Self.suggestsFasterDevice(clipCount: items.count)
                           ? " Long videos export fastest on your most powerful device, such as a Mac or an iPad with an M-series chip. With iCloud on, your clips are there too."
                           : ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            case .exporting(let progress):
                ProgressView(value: progress) {
                    Text("Exporting ^[\(items.count) clip](inflect: true)…")
                }
                HStack {
                    BackgroundWorkHint().font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel", role: .cancel) {
                        // Stopped on purpose, so there's nothing to carry on with.
                        isExportUnfinished = false
                        exportTask?.cancel()
                    }
                }
            case .finished(let url):
                ForEach(exportNotes, id: \.self) { note in
                    Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 12) {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        Task { await save(url) }
                    } label: {
                        Label(savedToPhotos ? "Saved" : "Save to Photos",
                              systemImage: savedToPhotos ? "checkmark.circle.fill" : "square.and.arrow.down")
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .disabled(savedToPhotos)
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(theme.canvas)
    }

    // MARK: - Rows

    private var periodSection: some View {
        Section {
            // A new period starts at its default day. Set here rather than on change, so
            // restoring a saved period and day doesn't reset the day.
            Picker("Period", selection: Binding(
                get: { rangeKind },
                set: { kind in
                    rangeKind = kind
                    if let start = Self.defaultStart(for: kind) { anchorDate = start }
                }
            )) {
                Text("Week").tag(ExportRange.Kind.week)
                Text("Month").tag(ExportRange.Kind.month)
                Text("Year").tag(ExportRange.Kind.year)
                Text("Custom").tag(ExportRange.Kind.custom)
            }
            .pickerStyle(.segmented)

            if rangeKind == .custom {
                DatePicker("From", selection: $anchorDate, in: ...Date.now, displayedComponents: .date)
                    // To never comes before From: moving From past it takes To along.
                    .onChange(of: anchorDate) { _, from in
                        if customEndDate < from { customEndDate = from }
                    }
                DatePicker("To", selection: $customEndDate, in: min(anchorDate, .now)...Date.now, displayedComponents: .date)
            } else {
                DatePicker("Starting", selection: $anchorDate, in: ...Date.now, displayedComponents: .date)
            }
        } header: {
            Text("Period")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(rangeText)
                if rangeKind != .year, !PlusStore.shared.isUnlocked {
                    Text("\(Image(systemName: PlusMark.symbol)) Week, month and custom periods are part of Plus. Try them in the preview; a year is free to export.")
                }
            }
        }
    }

    private var shapeRow: some View {
        NavigationLink(value: ExportEditor.shape) {
            LabeledContent {
                Text("\(ratio.rawValue) · \(framing == .fit ? String(localized: "Fit") : String(localized: "Fill"))")
            } label: {
                Label("Shape", systemImage: "aspectratio")
            }
        }
    }

    private var musicRow: some View {
        Group {
            NavigationLink(value: ExportEditor.music) {
                LabeledContent {
                    if let song = music.song {
                        Text(music.effectiveBPM.map { "\(song.displayTitle) · \($0.formatted(.number.precision(.fractionLength(0...1)))) BPM" } ?? song.displayTitle)
                            .lineLimit(1)
                    } else {
                        Text("None")
                    }
                } label: {
                    Label {
                        HStack(spacing: 5) {
                            if plusFeaturesInUse.contains(.ownSongTempo) { PlusMark() }
                            Text("Music")
                        }
                    } icon: {
                        Image(systemName: "music.note")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var clipLengthFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            if music.clipsInSeconds, music.effectiveBPM != nil {
                Label("In seconds, clips won't change in time with the music.", systemImage: "exclamationmark.triangle")
            }
            if let shortestDuration,
               ExportTiming.freezesAtEnd(clipLength: settings.clipLength, sourceDuration: shortestDuration) {
                Label(
                    "Some clips are shorter than this, so they'll freeze on their last frame until it's time for the next. The shortest is \(ClipLengthControl.seconds(shortestDuration, digits: 1)).",
                    systemImage: "exclamationmark.triangle"
                )
            } else if !(music.clipsInSeconds && music.effectiveBPM != nil) {
                Text("Each clip uses its middle part.")
            }
        }
    }

    private var dateRow: some View {
        NavigationLink(value: ExportEditor.date) {
            LabeledContent {
                Text(showsTimestamp ? timestamp.position.title : String(localized: "Off"))
            } label: {
                Label { PlusLabel("Date on Clips") } icon: { Image(systemName: "calendar") }
            }
        }
    }

    private var timelineRow: some View {
        NavigationLink(value: ExportEditor.timeline) {
            LabeledContent {
                Text(Self.durationText(videoDuration)).monospacedDigit()
            } label: {
                Label("Timeline", systemImage: "timeline.selection")
            }
        }
    }

    private var resetSection: some View {
        Section {
            Button("Reset to Defaults", role: .destructive) { isConfirmingReset = true }
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Editors

    @ViewBuilder
    private func editorView(_ editor: ExportEditor) -> some View {
        switch editor {
        case .shape:
            ShapeEditorView(ratioRaw: $ratioRaw, framingRaw: $framingRaw, preference: preference)
        case .music:
            MusicEditorView(music: $music, clipLength: $clipLength)
        case .date:
            DateEditorView(firstDay: range.start, music: $music)
        case .opening, .ending:
            BookendEditorView(
                side: editor == .opening ? .opening : .ending,
                music: $music, clipLength: settings.clipLength, items: items, settings: settings,
                rangeKind: rangeKind, range: range,
                onOpenTimeline: { open(.timeline) }
            )
        case .timeline:
            TimelineEditorView(
                music: $music, clipLength: $clipLength, items: items, itemsVersion: itemsCache.version,
                settings: settings,
                onOpenMusic: { open(.music) },
                onOpenBookend: { side in open(side == .opening ? .opening : .ending) },
                onAddBookend: { side in setBookend(side, on: true) }
            )
        }
    }

    @ToolbarContentBuilder
    private func editorToolbar(_ editor: ExportEditor) -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Back", systemImage: "chevron.backward") {
                if snapshots.last.map({ $0 != snapshot }) ?? false {
                    isConfirmingDiscard = true
                } else {
                    path.removeLast()
                }
            }
            .accessibilityHint("Goes back without the changes made here.")
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { done(editor) }
            .accessibilityHint("Keeps the changes and goes back.")
        }
    }

    /// Keeps the changes and goes back. Simple hides most of the timeline, so a song that
    /// stops before the video is said once more, with a way to loop it.
    private func done(_ editor: ExportEditor) {
        if editor == .timeline, isTimelineSimple, musicEndsEarlyNote != nil {
            isConfirmingMusicEnd = true
        } else {
            path.removeLast()
        }
    }

    private var musicEndsEarlyNote: String? {
        TimelineEditorView.musicEndsEarlyNote(TrackLayout(music: music, clipLength: clipLength, clipCount: items.count))
    }

    /// Opens an editor on top of the current one, or goes back to it if it's already open
    /// further down (keeping the changes made since).
    private func open(_ editor: ExportEditor) {
        if let index = path.firstIndex(of: editor) {
            path.removeSubrange((index + 1)...)
        } else {
            path.append(editor)
        }
    }

    /// One snapshot per open editor, taken as it opens.
    private func syncSnapshots() {
        while snapshots.count < path.count { snapshots.append(snapshot) }
        if snapshots.count > path.count { snapshots.removeSubrange(path.count...) }
    }

    /// Back, confirmed: everything goes back to how it was when this editor opened.
    private func discardEditor() {
        guard let saved = snapshots.last else { return }
        restore(saved)
        path.removeLast()
    }

    /// Puts back everything an editor can change, as it was in `saved`.
    private func restore(_ saved: EditorSnapshot) {
        if saved.clipLength != clipLength {
            isRestoringClipLength = true
            clipLength = saved.clipLength
        }
        music = saved.music
        ratioRaw = saved.ratioRaw
        framingRaw = saved.framingRaw
        showsYear = saved.showsYear
        showsMonth = saved.showsMonth
        showsTimestamp = saved.showsTimestamp
        positionRaw = saved.positionRaw
        styleRaw = saved.styleRaw
        timestampFontRaw = saved.timestampFontRaw
    }

    /// Everything an editor can change.
    private var snapshot: EditorSnapshot {
        EditorSnapshot(
            music: music, clipLength: clipLength, ratioRaw: ratioRaw, framingRaw: framingRaw,
            showsYear: showsYear, showsMonth: showsMonth, showsTimestamp: showsTimestamp,
            positionRaw: positionRaw, styleRaw: styleRaw, timestampFontRaw: timestampFontRaw
        )
    }

    // MARK: - State

    private var preference: FilmingPreference { FilmingPreference(rawValue: preferenceRaw) ?? .horizontal }
    private var ratio: ExportRatio { ExportRatio(rawValue: ratioRaw) ?? ExportRatio.defaultRatio(for: preference) }
    private var framing: Framing { Framing(rawValue: framingRaw) ?? .fill }

    /// Built from the slider's value, exact (whole beats with a tempo).
    private var settings: ExportSettings {
        var settings = ExportSettings(clipLength: clipLength, ratio: ratio, framing: framing)
        settings.timestampPosition = timestamp.position
        settings.timestampFont = timestamp.font
        return settings
    }

    private var timestamp: TimestampSettings {
        TimestampSettings(
            isShown: showsTimestamp,
            showsYear: showsYear,
            showsMonth: showsMonth,
            position: TimestampSettings.Position(rawValue: positionRaw) ?? .bottomLeft,
            style: TimestampSettings.DateStyle(rawValue: styleRaw) ?? .short,
            font: TextFont(rawValue: timestampFontRaw) ?? .system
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

    /// The range's clips, kept between redraws by `itemsCache`.
    private var items: [ExportItem] { itemsCache.items }

    /// Long exports are much quicker on an M-series Mac or iPad, so they're suggested,
    /// unless this already is a Mac.
    private static func suggestsFasterDevice(clipCount: Int) -> Bool {
        clipCount > 60 && !ProcessInfo.processInfo.isiOSAppOnMac
    }

    private var layout: TrackLayout {
        TrackLayout(music: music, clipLength: settings.clipLength, clipCount: items.count)
    }

    /// The whole video, to the End line, in whole frames as the export makes it.
    private var videoDuration: Double {
        guard !items.isEmpty else { return 0 }
        return Double(composed.totalFrames) / Double(ExportSettings.framesPerSecond)
    }

    private var composed: ExportComposer.Result {
        itemsCache.composed(music: music, clipLength: settings.clipLength, day: range.start)
    }

    /// The Opening and Ending as the preview plays them, from the same plans as the export.
    private var previewBookends: PreviewBookends {
        var volumes: [BookendSide: Double] = [:]
        for (side, bookend) in [(BookendSide.opening, music.opening), (.ending, music.ending)] {
            if let media = bookend.customMedia, media.hasAudio {
                volumes[side] = SoundLevel.mixed(clip: media.sound, clipSound: music.clipSound)
            }
        }
        let timeline = ClipTimeline(clipsStart: music.clipsStart, clipLength: settings.clipLength, clipCount: items.count)
        return PreviewBookends(composed, timeline: timeline, volumes: volumes)
    }

    // MARK: - Opening and Ending rows

    /// A switch, and a tap on the row opens its settings. The summary says what it shows,
    /// or how to bring it back when it's hidden.
    private func bookendRow(_ side: BookendSide) -> some View {
        let bookend = side == .opening ? music.opening : music.ending
        let title: LocalizedStringKey = side == .opening ? "Opening" : "Ending"
        return HStack(spacing: 12) {
            Button {
                open(side == .opening ? .opening : .ending)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: side == .opening ? "text.below.photo" : "photo.badge.checkmark")
                        .foregroundStyle(.tint)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if usesPlus(side) { PlusMark() }
                            Text(title).foregroundStyle(.primary)
                        }
                        Text(bookendSummary(side))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(side == .opening ? "Opens the Opening's settings." : "Opens the Ending's settings.")
            Toggle(isOn: Binding(get: { bookend.isOn }, set: { setBookend(side, on: $0) })) { Text(title) }
                .labelsHidden()
        }
        .sensoryFeedback(.selection, trigger: bookend.isOn)
    }

    /// True when this side's own photo or clip, or its own words, are part of Plus.
    private func usesPlus(_ side: BookendSide) -> Bool {
        let bookend = side == .opening ? music.opening : music.ending
        guard bookend.isOn else { return false }
        var alone = MusicSettings()
        if side == .opening { alone.opening = bookend } else { alone.ending = bookend }
        return !PlusPolicy.exportFeatures(period: rangeKind, range: range, showsDate: false, music: alone)
            .filter { $0 == .bookendMedia || $0 == .bookendText }.isEmpty
    }

    /// The Plus features this export uses, empty once Plus is unlocked.
    private var plusFeaturesInUse: [PlusFeature] {
        guard !PlusStore.shared.isUnlocked else { return [] }
        return PlusPolicy.exportFeatures(period: rangeKind, range: range, showsDate: showsTimestamp, music: music)
    }

    private func bookendSummary(_ side: BookendSide) -> String {
        let bookend = side == .opening ? music.opening : music.ending
        guard bookend.isOn else { return String(localized: "Off") }
        let isShown = side == .opening ? layout.openingRange != nil : layout.endingRange != nil
        guard isShown else {
            return side == .opening
                ? String(localized: "Move Days right to show the Opening")
                : String(localized: "Move the End line right to show the Ending")
        }
        let background = switch bookend.background {
        case .freezeFrame: String(localized: "Freeze frame")
        case .black: String(localized: "Black")
        case .custom: bookend.media?.isMoving == true ? String(localized: "Clip") : String(localized: "Photo")
        }
        return [bookend.shownText?.replacingOccurrences(of: "\n", with: " "), background].compactMap(\.self).joined(separator: " · ")
    }

    private func setBookend(_ side: BookendSide, on isOn: Bool) {
        switch side {
        case .opening:
            music.setOpening(isOn, clipLength: settings.clipLength)
            if isOn { music.opening.applyOpeningDefaults(for: rangeKind, range: range) }
        case .ending:
            music.setEnding(isOn)
        }
    }

    private var rangeText: String {
        let range = range
        return "\(range.start.startDate(in: .current).formatted(date: .abbreviated, time: .omitted)) – \(range.end.startDate(in: .current).formatted(date: .abbreviated, time: .omitted))"
    }

    static func durationText(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }

    /// The sound and timing the export uses.
    private var soundPlan: SoundPlan {
        let composed = ExportComposer.compose(music: music, clipLength: settings.clipLength, items: items, day: range.start)
        var plan = SoundPlan(clipsStart: music.clipsStart, clipSound: music.clipSound, endPadding: music.endPadding, composed: composed)
        plan.music = MusicPlacement(music: music, composed: composed)
        return plan
    }

    /// Picks up where the last visit left off, exported or not: the saved draft, period
    /// and days. A song or picture whose copy has gone is dropped on its own, keeping
    /// everything else, and the user is told. Copies nothing uses are cleared away.
    private func startFresh() {
        guard !hasLoadedDraft else { return }
        hasLoadedDraft = true
        var draft = (try? JSONDecoder().decode(MusicSettings.self, from: draftData)) ?? {
            var fresh = MusicSettings()
            fresh.clipSound = (try? JSONDecoder().decode(SoundLevel.self, from: clipSoundData)) ?? .full
            return fresh
        }()
        // A song or picture whose copy has gone can't be used; the rest is kept.
        var missing: [String] = []
        if let song = draft.song, !song.isBuiltIn, !Self.exists(try? MusicLibrary.url(for: song)) {
            missing.append(String(localized: "the song \u{201C}\(song.displayTitle)\u{201D}"))
            draft = draft.withoutMissingSong()
        }
        for side in BookendSide.allCases {
            var bookend = side == .opening ? draft.opening : draft.ending
            if let media = bookend.media, !Self.exists(try? BookendLibrary.url(for: media)) {
                bookend.media = nil
                if bookend.background == .custom { bookend.background = .freezeFrame }
                if side == .opening { draft.opening = bookend } else { draft.ending = bookend }
                missing.append(side == .opening ? String(localized: "the Opening's photo or clip") : String(localized: "the Ending's photo or clip"))
            }
        }
        if !missing.isEmpty {
            missingFilesMessage = String(localized: "Couldn't find \(missing.formatted(.list(type: .and))), so it's been removed. Everything else is as you left it.")
        }
        MusicLibrary.removeAll(keeping: Set([draft.song?.path].compactMap(\.self)))
        BookendLibrary.removeAll(keeping: Set([draft.opening.media, draft.ending.media].compactMap { media in
            media.flatMap { $0.source == .library ? $0.mediaPath : nil }
        }))
        music = draft
        // The period and its days as they were left.
        if let kind = ExportRange.Kind(rawValue: periodRaw) {
            rangeKind = kind
            anchorDate = Self.defaultStart(for: kind) ?? .now
        }
        let today = DayKey.today
        if let start = DayKey(startDayRaw), start <= today {
            anchorDate = start.startDate(in: .current)
        }
        if let end = DayKey(customEndDayRaw), end <= today {
            customEndDate = end.startDate(in: .current)
        }
        // Dates saved before To was kept after From may be the wrong way round.
        if customEndDate < anchorDate { customEndDate = anchorDate }
        music.opening.applyOpeningDefaults(for: rangeKind, range: range)
        // A length saved before a tempo was set, or from an older version, lands on the
        // slider's steps.
        clipLength = Tempo.snapped(clipLength, bpm: music.clipBPM)
    }

    /// Here or in iCloud: a copy synced from another device may not have downloaded yet.
    private static func exists(_ url: URL?) -> Bool {
        url.map(MediaStore.exists) ?? false
    }

    /// Saves the period's days, which are kept after exporting too.
    private func saveDates() {
        guard hasLoadedDraft else { return }
        startDayRaw = DayKey(date: anchorDate, timeZone: .current).string
        customEndDayRaw = DayKey(date: customEndDate, timeZone: .current).string
    }

    private func saveDraft() {
        guard hasLoadedDraft else { return }
        // Everything, exported or not, so a small tweak and another export is easy.
        draftData = (try? JSONEncoder().encode(music)) ?? Data()
    }

    private func resetToDefaults() {
        if let song = music.song { MusicLibrary.remove(song) }
        music = MusicSettings()
        draftData = Data()
        startDayRaw = ""
        customEndDayRaw = ""
        rangeKind = AppSettings.defaultExportPeriod
        anchorDate = Self.defaultStart(for: rangeKind) ?? .now
        customEndDate = .now
        clipLength = ExportSettings.defaultClipLength
        ratioRaw = ""
        framingRaw = Framing.fill.rawValue
        clipSoundData = Data()
        // Date on Clips, with its font, is part of the export too.
        let date = TimestampSettings()
        showsTimestamp = AppSettings.defaultShowsTimestamp && date.isShown
        showsYear = date.showsYear
        showsMonth = date.showsMonth
        positionRaw = date.position.rawValue
        styleRaw = date.style.rawValue
        timestampFontRaw = date.font.rawValue
        isFontForAllText = false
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
        // Stays set if the export is stopped other than by the user, so Export offers to
        // carry on; the clips rendered so far are cached, so it picks up from there.
        isExportUnfinished = true
        var background: ExportBackgroundTask?
        background = ExportBackgroundTask(
            title: String(localized: "Exporting your video"),
            subtitle: rangeText
        ) {
            // iOS ended the background time: stop, keeping what's rendered.
            exportTask?.cancel()
        }
        exportTask = Task {
            var succeeded = false
            defer { background?.end(success: succeeded) }
            do {
                let output = try await ExportService.export(items, settings: settings, sound: sound) { progress in
                    if case .exporting = phase { phase = .exporting(progress) }
                    background?.update(progress)
                }
                succeeded = true
                isExportUnfinished = false
                exportNotes = output.notes
                phase = .finished(output.url)
                // A finished video is a good moment to ask for a rating, once it's due.
                ReviewPrompt.exportFinished()
                try? await Task.sleep(for: .seconds(1.5))
                ReviewPrompt.askIfDue(clipCount: entries.onePerDay().count, using: requestReview)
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

    /// Off the main thread and several files at once, remembered for next time.
    private func loadShortestDuration() async {
        let shortest = await ExportService.shortestMovingDuration(of: items)
        guard !Task.isCancelled else { return }
        shortestDuration = shortest
    }

    #if DEBUG
    /// Testing aids:
    /// - `-clipLength 2.5` sets the slider; `-exportStart yyyy-MM-dd` starts the period there.
    /// - `-importSong /path/to/file` adds that song; `-songBPM 120` sets its tempo.
    /// - `-builtInSong Rock` uses a built-in song; `-loopSong YES` loops the song;
    ///   `-clipsInSeconds YES` keeps clip lengths in seconds; `-noSong YES` removes the song.
    /// - `-openEditor music|shape|date|opening|ending|timeline` opens an editor
    ///   (`-openMusic YES` is the same as `-openEditor timeline` with a song).
    /// - `-runExport YES` starts the export as soon as the screen opens.
    private func runDebugArguments() async {
        // The draft loads first, so these apply on top of it and are saved.
        startFresh()
        guard DebugLaunch.once("export") else { return }
        let defaults = UserDefaults.standard
        let length = defaults.double(forKey: "clipLength")
        if length > 0 { clipLength = ExportSettings.normalisedClipLength(length) }
        if let start = defaults.string(forKey: "exportStart").flatMap(DayKey.init) {
            anchorDate = start.startDate(in: .current)
        }
        if let path = defaults.string(forKey: "importSong"),
           let song = try? await MusicLibrary.importSong(from: URL(fileURLWithPath: path)) {
            music.setSong(song)
            let bpm = defaults.double(forKey: "songBPM")
            if bpm > 0 { music.bpm = bpm; music.tempoChanged(from: nil) }
            clipLength = music.clipLengthAfterTempoChange(clipLength)
        }
        // `-builtInSong Rock` uses that built-in song; `-loopSong YES` loops it.
        if let name = defaults.string(forKey: "builtInSong"),
           let builtIn = MusicLibrary.builtInSongs.first(where: { $0.name == name }) {
            music.setSong(builtIn.song)
            clipLength = music.clipLengthAfterTempoChange(clipLength)
        }
        if defaults.bool(forKey: "loopSong") { music.loopsSong = true }
        if defaults.bool(forKey: "clipsInSeconds") { music.clipsInSeconds = true; clipLength = music.clipLengthAfterTempoChange(clipLength) }
        // `-noSong YES` starts without a song, to see the song list.
        if defaults.bool(forKey: "noSong"), music.song != nil { music.removeSong() }
        // `-opening YES` / `-ending YES` turn them on; `-openingText "Hi"` sets its text.
        if defaults.bool(forKey: "opening") { setBookend(.opening, on: true) }
        // `-openingLength 1.5` shortens the Opening away from 0:00; `0` joins it again.
        if let length = defaults.object(forKey: "openingLength") as? String, let seconds = Double(length) {
            music.openingLength = seconds
            music.isOpeningJoined = seconds <= 0
        }
        if defaults.bool(forKey: "ending") { setBookend(.ending, on: true) }
        if let text = defaults.string(forKey: "openingText") {
            music.opening.showsText = true
            music.opening.text = text
            music.opening.isTextEdited = true
            music.opening.isShowsTextEdited = true
        }
        if let fade = defaults.string(forKey: "openingFade") { music.opening.fade = fade == "full" ? .fullLength : .seconds(Double(fade) ?? 1) }
        if defaults.bool(forKey: "openingBlack") { music.opening.background = .black }
        // `-endingText "Bye"`, `-endPadding 5` (the End line, after the Ending is on),
        // `-endingLength 2` (shortens it away from the End line).
        if let text = defaults.string(forKey: "endingText") {
            music.ending.showsText = true
            music.ending.text = text
            music.ending.isTextEdited = true
            music.ending.isShowsTextEdited = true
        }
        if defaults.double(forKey: "endPadding") > 0 {
            music.endPadding = defaults.double(forKey: "endPadding")
            if music.isEndingJoined { music.endingLength = music.endPadding }
        }
        if defaults.double(forKey: "endingLength") > 0 {
            music.endingLength = defaults.double(forKey: "endingLength")
            music.isEndingJoined = false
        }
        let editors: [String: ExportEditor] = [
            "shape": .shape, "music": .music, "date": .date, "opening": .opening, "ending": .ending, "timeline": .timeline,
        ]
        if let name = defaults.string(forKey: "openEditor"), let editor = editors[name] { path = [editor] }
        if defaults.bool(forKey: "openMusic") { path = [.timeline] }
        if defaults.bool(forKey: "largePreview") { isPreviewLarge = true }
        // `-pressBack YES`: after opening an editor, change the clip sound and press Back.
        if defaults.bool(forKey: "pressBack"), !path.isEmpty {
            try? await Task.sleep(for: .seconds(1))
            music.clipSound = SoundLevel(volume: 0.33)
            isConfirmingDiscard = true
        }
        // `-pressDone YES`: after opening an editor, press Done.
        if defaults.bool(forKey: "pressDone"), let editor = path.last {
            try? await Task.sleep(for: .seconds(1))
            done(editor)
        }
        // `-resetExport YES` presses Reset to Defaults (after confirming), for testing.
        if defaults.bool(forKey: "resetExport") { resetToDefaults() }
        // Through the same Plus check as Export Video.
        if defaults.bool(forKey: "runExport") {
            if plusFeaturesInUse.isEmpty { startExport() } else { plusAsk = plusFeaturesInUse }
        }
    }
    #endif
}

private struct EditorSnapshot: Equatable {
    let music: MusicSettings
    let clipLength: Double
    let ratioRaw: String
    let framingRaw: String
    let showsYear: Bool
    let showsMonth: Bool
    let showsTimestamp: Bool
    let positionRaw: String
    let styleRaw: String
    let timestampFontRaw: String
}

private struct PreviewKey: Equatable {
    /// `ExportItemsCache.version`: changes whenever any clip does.
    let clips: Int
    let clipLength: Double
    let isAnimated: Bool
    let music: MusicSettings
    let isPaused: Bool

    static let paused = PreviewKey(clips: -1, clipLength: 0, isAnimated: false, music: MusicSettings(), isPaused: true)
}
