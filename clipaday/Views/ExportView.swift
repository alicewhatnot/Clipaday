import ClipCore
import SwiftData
import SwiftUI

/// Pick a range, clip length, shape and framing, then render one video.
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Entry.day) private var entries: [Entry]
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = FilmingPreference.horizontal.rawValue

    @State private var rangeKind: ExportRange.Kind = .month
    @State private var anchorDate = Date.now
    @State private var customEndDate = Date.now
    @State private var clipLength = 1.0
    /// Nil until the user picks one, so the default follows the filming preference.
    @State private var chosenRatio: ExportRatio?
    @State private var framing: Framing = .fill
    @State private var phase: Phase = .idle
    @State private var exportTask: Task<Void, Never>?
    @State private var previewFrames: [PreviewFrame] = []
    /// How long the shortest video or Live Photo in the range moves for, to warn when
    /// the chosen length is longer.
    @State private var shortestDuration: Double?
    @State private var savedToPhotos = false

    private enum Phase: Equatable {
        case idle
        case exporting(Double)
        case finished(URL)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                // In a header rather than a row: a form row clips its content to its
                // rounded corners, which cut into the picture and the note.
                Section {
                } header: {
                    ExportPreview(
                        frames: previewFrames,
                        isEmpty: items.isEmpty,
                        ratio: ratio,
                        framing: framing,
                        secondsPerFrame: clipLength
                    )
                    .frame(maxWidth: .infinity)
                    .textCase(nil)
                    .listRowInsets(EdgeInsets())
                }

                rangeSection
                clipLengthSection
                shapeSections
                framingSection
                exportSection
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
            // Reloads when the range's clips or their rotation change, not for shape,
            // framing or length, which the preview applies as it draws.
            .task(id: items.map { "\($0.mediaPath)#\($0.quarterTurns)" }) { await loadPreview() }
            .task(id: items.map(\.mediaPath)) { await loadShortestDuration() }
            .onChange(of: settings) { resetResult() }
            .onChange(of: range) { resetResult() }
            // A light tick for each choice. The slider ticks once per tenth of a second,
            // as its value only changes in whole steps.
            .sensoryFeedback(.selection, trigger: rangeKind)
            .sensoryFeedback(.selection, trigger: clipLength)
            .sensoryFeedback(.selection, trigger: ratio)
            .sensoryFeedback(.selection, trigger: framing)
            #if DEBUG
            // Testing aids: `-runExport YES` starts the export as soon as the screen opens.
            .task {
                // `-clipLength 2.5` sets the slider.
                let length = UserDefaults.standard.double(forKey: "clipLength")
                if length > 0 { clipLength = ExportSettings.normalisedClipLength(length) }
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

            if rangeKind == .custom {
                DatePicker("From", selection: $anchorDate, in: ...Date.now, displayedComponents: .date)
                DatePicker("To", selection: $customEndDate, in: ...Date.now, displayedComponents: .date)
            } else {
                DatePicker("Includes", selection: $anchorDate, in: ...Date.now, displayedComponents: .date)
            }
        } header: {
            Text("Range")
        } footer: {
            Text(summary)
        }
    }

    private var clipLengthSection: some View {
        Section {
            LabeledContent("Clip Length") {
                Text(Self.lengthText(clipLength))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: clipLength))
            }
            Slider(
                value: $clipLength,
                in: ExportSettings.clipLengthRange,
                step: ExportSettings.clipLengthStep
            ) {
                Text("Clip Length")
            } minimumValueLabel: {
                Text(Self.lengthText(ExportSettings.clipLengthRange.lowerBound))
            } maximumValueLabel: {
                Text(Self.lengthText(ExportSettings.clipLengthRange.upperBound))
            }
            .accessibilityValue(Self.lengthText(clipLength))
            .font(.footnote)
            .foregroundStyle(.secondary)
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
        seconds.formatted(.number.precision(.fractionLength(1))) + "s"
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
    private var settings: ExportSettings { ExportSettings(clipLength: clipLength, ratio: ratio, framing: framing) }

    private var range: ExportRange {
        ExportRange.make(
            rangeKind,
            containing: DayKey(date: anchorDate, timeZone: .current),
            customEnd: DayKey(date: customEndDate, timeZone: .current),
            firstWeekday: Calendar.current.firstWeekday
        )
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
                quarterTurns: entry.quarterTurns
            )
        }
    }

    private var summary: String {
        let range = range
        let dates = "\(range.start.startDate(in: .current).formatted(date: .abbreviated, time: .omitted)) – \(range.end.startDate(in: .current).formatted(date: .abbreviated, time: .omitted))"
        let count = items.count
        // Exact: every clip takes the chosen length, short ones holding their last frame.
        let seconds = Duration.seconds(Double(count) * settings.clipLength)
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
        let items = items
        let settings = settings
        savedToPhotos = false
        phase = .exporting(0)
        let endBackgroundWork = BackgroundWork.begin("Export")
        exportTask = Task {
            defer { endBackgroundWork() }
            do {
                let url = try await ExportService.export(items, settings: settings) { progress in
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

    /// Loads stills for the preview one at a time, so it starts as soon as the first is
    /// ready. A long range is sampled down to `Recap.maximumFrames`.
    private func loadPreview() async {
        let sources = Recap.sample(items).map {
            PreviewFrame.Source(day: $0.day, url: $0.mediaURL, isVideo: $0.kind == .video, quarterTurns: $0.quarterTurns)
        }
        previewFrames = []
        for source in sources {
            guard !Task.isCancelled else { return }
            if let frame = await PreviewFrame.load(source) {
                previewFrames.append(frame)
            }
        }
    }
}

/// One still in the export preview, already turned by the clip's rotation.
private struct PreviewFrame: Sendable {
    let day: DayKey
    let image: UIImage

    struct Source: Sendable {
        let day: DayKey
        let url: URL
        let isVideo: Bool
        let quarterTurns: Int
    }

    /// Off the main thread, so scrolling the form stays smooth while stills decode.
    /// 480 pixels is sharp enough for the card and keeps 60 stills to about 40 MB.
    @concurrent
    static func load(_ source: Source) async -> PreviewFrame? {
        await MediaStore.download([source.url])
        let image = source.isVideo
            ? await ThumbnailService.thumbnail(forVideoAt: source.url, maxPixelSize: 480)
            : ThumbnailService.thumbnail(forImageAt: source.url, maxPixelSize: 480)
        return image.map { PreviewFrame(day: source.day, image: ThumbnailService.rotated($0, quarterTurns: source.quarterTurns)) }
    }
}

/// A flipbook of the range's clips in the chosen shape and framing, each held for the
/// chosen clip length. Stills only, to keep it light; the note underneath says so.
/// It mirrors the renderer: Fit shows the whole picture over a blurred, darkened fill;
/// Fill crops.
private struct ExportPreview: View {
    let frames: [PreviewFrame]
    let isEmpty: Bool
    let ratio: ExportRatio
    let framing: Framing
    let secondsPerFrame: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            Color.black
                .aspectRatio(CGFloat(ratio.widthUnits) / CGFloat(ratio.heightUnits), contentMode: .fit)
                .frame(maxHeight: 280)
                .overlay { content }
                // Square corners: rounding cut into the picture and the date label.
                .clipped()
                .animation(.snappy, value: ratio)
                .animation(.snappy, value: framing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview of \(frames.count) clips in \(ratio.rawValue), \(framing == .fit ? "fit" : "fill")")

            Text("Static preview")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if isEmpty {
            Text("No clips in this range").font(.footnote).foregroundStyle(.white.opacity(0.7))
        } else if frames.isEmpty {
            ProgressView().tint(.white)
        } else if reduceMotion || frames.count == 1 {
            frameView(frames[0])
        } else {
            TimelineView(.periodic(from: .now, by: secondsPerFrame)) { context in
                // From the clock rather than a counter, so it keeps going after a redraw.
                let index = Int(context.date.timeIntervalSinceReferenceDate / secondsPerFrame) % frames.count
                frameView(frames[index])
            }
        }
    }

    private func frameView(_ frame: PreviewFrame) -> some View {
        // Explicit sizes, using the same scale rules as the renderer, so what's shown
        // here is what the export will look like.
        GeometryReader { geometry in
            let box = geometry.size
            let source = frame.image.size
            let fill = max(box.width / source.width, box.height / source.height)
            let fit = min(box.width / source.width, box.height / source.height)
            ZStack {
                Image(uiImage: frame.image)
                    .resizable()
                    .frame(width: source.width * fill, height: source.height * fill)
                    .blur(radius: framing == .fit ? 16 : 0)
                    .brightness(framing == .fit ? -0.3 : 0)
                if framing == .fit {
                    Image(uiImage: frame.image)
                        .resizable()
                        .frame(width: source.width * fit, height: source.height * fit)
                }
            }
            .frame(width: box.width, height: box.height)
        }
        .clipped()
        .overlay(alignment: .bottomLeading) {
            Text(frame.day.startDate(in: .current), format: .dateTime.day().month(.abbreviated))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: .capsule)
                .environment(\.colorScheme, .dark)
                .padding(8)
        }
    }
}
