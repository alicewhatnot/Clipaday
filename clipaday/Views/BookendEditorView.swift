import ClipCore
import PhotosUI
import SwiftData
import SwiftUI

/// The settings for the Opening or the Ending: background, text and fade. Its length comes
/// from the Timeline. Every control only shows while it applies.
struct BookendEditorView: View {
    let side: BookendSide
    @Binding var music: MusicSettings
    let clipLength: Double
    let items: [ExportItem]
    let settings: ExportSettings
    /// The period, for the Opening's default text.
    let rangeKind: ExportRange.Kind
    let range: ExportRange
    let onOpenTimeline: () -> Void

    @State private var stills = BookendStills()
    @State private var isChoosingPhoto = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var isChoosingDay = false
    @State private var isImporting = false
    @State private var isUnreadable = false
    @State private var soundAtDragStart: Double?
    @FocusState private var isEditingText: Bool

    private var bookend: Binding<Bookend> {
        side == .opening ? $music.opening : $music.ending
    }

    private var layout: TrackLayout {
        TrackLayout(music: music, clipLength: clipLength, clipCount: items.count)
    }

    /// Its length on the timeline, or nil while it's hidden.
    private var length: Double? {
        switch side {
        case .opening: layout.openingRange.map { $0.upperBound - $0.lowerBound }
        case .ending: layout.endingRange.map { $0.upperBound - $0.lowerBound }
        }
    }

    private var composed: ExportComposer.Result {
        ExportComposer.compose(music: music, clipLength: clipLength, items: items, day: range.start)
    }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                Toggle(side == .opening ? "Show Opening" : "Show Ending", isOn: Binding(
                    get: { bookend.wrappedValue.isOn },
                    set: { setOn($0) }
                ))
            } footer: {
                if !bookend.wrappedValue.isOn {
                    Text(side == .opening ? "A screen before Days, with optional text." : "A screen after Days, with optional text.")
                }
            }
            if bookend.wrappedValue.isOn {
                if length == nil {
                    hiddenSection
                } else {
                    cardSection
                    lengthSection
                }
                backgroundSection
                textSection.id("text")
                fadeSection
            }
        }
        #if DEBUG
        // Testing aid: `-openFonts opening|ending` scrolls to the text, where the font row is.
        .task {
            guard UserDefaults.standard.string(forKey: "openFonts") != nil else { return }
            try? await Task.sleep(for: .seconds(0.5))
            proxy.scrollTo("text", anchor: .center)
        }
        #endif
        }
        .canvasFormBackground()
        .photosPicker(isPresented: $isChoosingPhoto, selection: $pickedPhoto, matching: .any(of: [.images, .videos]))
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task { await importPicked(item) }
        }
        .sheet(isPresented: $isChoosingDay) {
            DayClipPicker { entry in
                choose(BookendMedia(
                    source: .day, mediaPath: entry.mediaPath, pairedVideoPath: entry.pairedVideoPath, kind: entry.kind,
                    quarterTurns: entry.quarterTurns, sound: entry.soundLevel, hasAudio: entry.hasAudio == true
                ))
            }
        }
        // A chosen day may since have been replaced or deleted.
        .task(id: bookend.wrappedValue.media) {
            guard let media = bookend.wrappedValue.media else { return isUnreadable = false }
            isUnreadable = !(await BookendLibrary.isReadable(media))
        }
        .sensoryFeedback(.selection, trigger: bookend.wrappedValue.background)
        .sensoryFeedback(.selection, trigger: bookend.wrappedValue.fade)
    }

    // MARK: - Sections

    private var hiddenSection: some View {
        Section {
            Label(side == .opening ? "Move Days right to show the Opening" : "Move the End line right to show the Ending", systemImage: "arrow.right")
            Button("Open Timeline", action: onOpenTimeline)
        } footer: {
            Text("Its settings are kept until then.")
        }
    }

    /// How it looks, at the moment its fade has finished.
    private var cardSection: some View {
        Section {
            let plan = side == .opening ? composed.opening : composed.ending
            let background = isUnreadable ? plan?.fallback : plan?.background
            BookendCardView(
                image: background.flatMap { stills.image(for: $0) },
                quarterTurns: background.map(Self.quarterTurns) ?? 0,
                text: bookend.wrappedValue.shownText,
                font: bookend.wrappedValue.font,
                blackness: 0,
                ratio: settings.ratio,
                framing: settings.framing
            )
            .aspectRatio(CGFloat(settings.ratio.widthUnits) / CGFloat(settings.ratio.heightUnits), contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 180)
            .clipShape(.rect(cornerRadius: 8))
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(side == .opening ? "Opening preview" : "Ending preview")
            .accessibilityValue(bookend.wrappedValue.shownText ?? String(localized: "No text"))
        }
    }

    private var lengthSection: some View {
        Section {
            LabeledContent("Length") {
                Text(lengthText).monospacedDigit()
            }
            Button("Change on the Timeline", action: onOpenTimeline)
        } footer: {
            Text(side == .opening
                 ? "The Opening runs from 0:00 to the first clip. Drag its edge on the Timeline to make it shorter."
                 : "The Ending runs from the last clip to the End line. Drag its edge on the Timeline to make it shorter.")
        }
    }

    private var lengthText: String {
        guard let length else { return "" }
        let seconds = ClipLengthControl.seconds(length, digits: 2)
        guard let bpm = music.effectiveBPM else { return seconds }
        let beats = length / Tempo.beatLength(bpm: bpm)
        let rounded = beats.rounded()
        return abs(beats - rounded) < 0.02
            ? String(localized: "\(Int(rounded)) beats · \(seconds)")
            : seconds
    }

    private var backgroundSection: some View {
        Section {
            backgroundRow(.freezeFrame, title: side == .opening ? "First Frame of First Clip" : "Last Frame of Last Clip", systemImage: "pause.rectangle")
            backgroundRow(.black, title: "Black", systemImage: "rectangle.fill")
            customRow
            if bookend.wrappedValue.background == .custom, let media = bookend.wrappedValue.media, media.hasAudio {
                SoundLevelRow(title: "Sound", level: Binding(
                    get: { media.sound },
                    set: { bookend.wrappedValue.media?.sound = $0 }
                ), dragStart: $soundAtDragStart)
            }
        } header: {
            Text("Background")
        } footer: {
            if bookend.wrappedValue.background == .custom, !PlusStore.shared.isUnlocked {
                Text("\(Image(systemName: PlusMark.symbol)) Your own photo or clip is part of Plus. Try it in the preview, but exporting with it needs Plus. The frame and black are free.")
            } else if bookend.wrappedValue.background == .custom, isUnreadable {
                Label("This photo or clip can't be read any more, so the freeze frame is used instead.", systemImage: "exclamationmark.triangle")
            } else if bookend.wrappedValue.background == .freezeFrame {
                Text(side == .opening ? "Holds the first frame the first clip shows." : "Holds the last frame the last clip shows.")
            } else if bookend.wrappedValue.background == .custom, bookend.wrappedValue.media?.isMoving == true {
                Text("Plays from its start, holding its last frame if it's shorter. Its sound is also set by Clip Sound on the Timeline.")
            }
        }
    }

    private func backgroundRow(_ background: BookendBackground, title: LocalizedStringKey, systemImage: String) -> some View {
        Button {
            bookend.wrappedValue.background = background
        } label: {
            HStack {
                Label(title, systemImage: systemImage).foregroundStyle(.primary)
                Spacer()
                if bookend.wrappedValue.background == background {
                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                }
            }
        }
        .accessibilityAddTraits(bookend.wrappedValue.background == background ? .isSelected : [])
    }

    /// Chooses a photo or clip. If the picker is cancelled, the background stays as it was.
    private var customRow: some View {
        HStack {
            Menu {
                Button("Choose from Photos", systemImage: "photo.on.rectangle") { isChoosingPhoto = true }
                Button("Choose from Your Days", systemImage: "calendar") { isChoosingDay = true }
            } label: {
                HStack {
                    Label {
                        PlusLabel(bookend.wrappedValue.media == nil ? "Photo or Clip…" : "Photo or Clip")
                    } icon: {
                        Image(systemName: "photo")
                    }
                    .foregroundStyle(.primary)
                    Spacer()
                    if isImporting { ProgressView() }
                    if bookend.wrappedValue.media != nil {
                        Text("Change").foregroundStyle(.tint)
                    }
                }
            }
            if bookend.wrappedValue.media != nil {
                Button {
                    bookend.wrappedValue.background = .custom
                } label: {
                    Image(systemName: bookend.wrappedValue.background == .custom ? "checkmark" : "circle")
                        .foregroundStyle(.tint).fontWeight(.semibold)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Use Photo or Clip")
                .accessibilityAddTraits(bookend.wrappedValue.background == .custom ? .isSelected : [])
            }
        }
    }

    private var textSection: some View {
        Section {
            Toggle("Text", isOn: Binding(
                get: { bookend.wrappedValue.showsText },
                set: {
                    bookend.wrappedValue.showsText = $0
                    bookend.wrappedValue.isShowsTextEdited = true
                }
            ))
            if bookend.wrappedValue.showsText {
                // The hint is only in the field: empty text shows nothing in the video.
                TextField(side == .opening ? "Add opening text" : "Add closing text", text: Binding(
                    get: { bookend.wrappedValue.text },
                    set: {
                        bookend.wrappedValue.text = $0
                        bookend.wrappedValue.isTextEdited = true
                    }
                ), axis: .vertical)
                .lineLimit(1...4)
                .focused($isEditingText)
                .accessibilityLabel(side == .opening ? "Opening text" : "Closing text")
                FontRow(
                    target: side == .opening ? .opening : .ending, music: $music,
                    sample: bookend.wrappedValue.shownText ?? (side == .opening ? String(localized: "Opening") : String(localized: "Ending")),
                    current: bookend.wrappedValue.font
                )
            }
        } footer: {
            if bookend.wrappedValue.showsText {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Centred, in white. Long text wraps and shrinks to fit.")
                    // Said without suggesting text itself is paid: the Opening's own
                    // words for the period are free.
                    if !PlusStore.shared.isUnlocked {
                        Text(side == .opening
                             ? "\(Image(systemName: PlusMark.symbol)) The text given for the period is free. Your own words are part of Plus: try them in the preview."
                             : "\(Image(systemName: PlusMark.symbol)) Words on the Ending are part of Plus. Try them in the preview, but exporting with them needs Plus.")
                    }
                }
            }
        }
    }

    private var fadeSection: some View {
        Section {
            let segment = length ?? 0
            let bpm = music.effectiveBPM
            let options = FadeOption.available(bpm: bpm, segment: segment)
            Picker(side == .opening ? "Fade In" : "Fade Out", selection: Binding(
                // A choice too long for the segment fades for the whole of it, and comes
                // back once there's room again.
                get: { options.contains(bookend.wrappedValue.fade) ? bookend.wrappedValue.fade : .fullLength },
                set: { bookend.wrappedValue.fade = $0 }
            )) {
                ForEach(options, id: \.self) { option in
                    Text(Self.title(option)).tag(option)
                }
            }
            .pickerStyle(.menu)
            if music.song != nil, bookend.wrappedValue.fade != .none {
                Toggle("Fade Music Too", isOn: bookend.fadesMusic)
            }
        } footer: {
            if bookend.wrappedValue.fade != .none {
                Text(side == .opening ? "Fades in from black, text and all." : "Fades out to black, text and all.")
            }
        }
    }

    static func title(_ option: FadeOption) -> String {
        switch option {
        case .none: String(localized: "None")
        case .seconds(let seconds): ClipLengthControl.seconds(seconds, digits: seconds < 1 ? 1 : 0)
        case .beats(let beats): beats == 1 ? String(localized: "1 beat") : String(localized: "\(beats) beats")
        case .fullLength: String(localized: "Full Length")
        }
    }

    private static func quarterTurns(_ background: BookendPlan.Background) -> Int {
        switch background {
        case .black: 0
        case .freezeFrame(let item, _, _), .media(let item): item.quarterTurns
        }
    }

    // MARK: - Actions

    private func setOn(_ isOn: Bool) {
        switch side {
        case .opening:
            music.setOpening(isOn, clipLength: clipLength)
            if isOn { music.opening.applyOpeningDefaults(for: rangeKind, range: range) }
        case .ending:
            music.setEnding(isOn)
        }
    }

    private func choose(_ media: BookendMedia) {
        bookend.wrappedValue.media = media
        bookend.wrappedValue.background = .custom
    }

    private func importPicked(_ item: PhotosPickerItem) async {
        isImporting = true
        defer {
            isImporting = false
            pickedPhoto = nil
        }
        if let media = await BookendLibrary.importPicked(item) {
            choose(media)
        } else {
            isUnreadable = true
        }
    }
}

/// One of the user's saved days, chosen for an Opening or Ending background.
struct DayClipPicker: View {
    let onPick: (Entry) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Entry.day, order: .reverse) private var entries: [Entry]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(entries.onePerDay().values.sorted { $0.day > $1.day }) { entry in
                        Button {
                            onPick(entry)
                            dismiss()
                        } label: {
                            DayThumbnail(entry: entry)
                        }
                        .accessibilityLabel(entry.dayKey.map { $0.startDate(in: .current).formatted(date: .long, time: .omitted) } ?? entry.day)
                    }
                }
                .padding(4)
            }
            .navigationTitle("Your Days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

private struct DayThumbnail: View {
    let entry: Entry
    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    QuarterTurned(quarterTurns: entry.quarterTurns) {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if let key = entry.dayKey {
                    Text(key.startDate(in: .current).formatted(.dateTime.day().month(.abbreviated)))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(4)
                }
            }
            .task {
                guard let url = try? MediaStore.url(for: entry.mediaPath) else { return }
                image = switch entry.kind {
                case .video: await ThumbnailService.thumbnail(forVideoAt: url, maxPixelSize: 300)
                case .photo, .livePhoto: await Self.still(url)
                }
            }
    }

    @concurrent
    private static func still(_ url: URL) async -> UIImage? {
        ThumbnailService.thumbnail(forImageAt: url, maxPixelSize: 300)
    }
}
