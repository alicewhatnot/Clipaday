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
    @State private var framing: Framing = .fit
    @State private var phase: Phase = .idle
    @State private var exportTask: Task<Void, Never>?
    @State private var previewImage: UIImage?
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
                Section {
                    RatioPreview(image: previewImage, ratio: ratio, framing: framing)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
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
            .task(id: items.first?.mediaPath) { await loadPreview() }
            .onChange(of: settings) { resetResult() }
            .onChange(of: range) { resetResult() }
            #if DEBUG
            // Testing aid: `-runExport YES` starts the export as soon as the screen opens.
            .task {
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
        Section("Length of Each Clip") {
            Picker("Clip Length", selection: $clipLength) {
                ForEach(ExportSettings.clipLengths, id: \.self) { length in
                    Text(length.formatted(.number.precision(.fractionLength(0...1))) + "s").tag(length)
                }
            }
            .pickerStyle(.segmented)
        }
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
        // An upper bound: clips shorter than the chosen length are used whole.
        let seconds = Duration.seconds(Double(count) * clipLength)
        return String(localized: "\(dates). \(count) clips, up to \(seconds.formatted(.time(pattern: .minuteSecond))).")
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

    private func loadPreview() async {
        guard let item = items.first else {
            previewImage = nil
            return
        }
        await MediaStore.download([item.mediaURL])
        let image = switch item.kind {
        case .video: await ThumbnailService.thumbnail(forVideoAt: item.mediaURL, maxPixelSize: 800)
        case .photo, .livePhoto: ThumbnailService.thumbnail(forImageAt: item.mediaURL, maxPixelSize: 800)
        }
        // Turned the same way the export will be, so the preview matches it.
        previewImage = image.map { ThumbnailService.rotated($0, quarterTurns: item.quarterTurns) }
    }
}

/// How the first clip will look in the chosen shape and framing. It mirrors the
/// renderer: Fit shows the whole picture over a blurred, darkened fill; Fill crops.
private struct RatioPreview: View {
    let image: UIImage?
    let ratio: ExportRatio
    let framing: Framing

    var body: some View {
        Color.black
            .aspectRatio(CGFloat(ratio.widthUnits) / CGFloat(ratio.heightUnits), contentMode: .fit)
            .frame(maxHeight: 280)
            .overlay {
                if let image {
                    // Explicit sizes, using the same scale rules as the renderer, so what's
                    // shown here is what the export will look like.
                    GeometryReader { geometry in
                        let box = geometry.size
                        let source = image.size
                        let fill = max(box.width / source.width, box.height / source.height)
                        let fit = min(box.width / source.width, box.height / source.height)
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: source.width * fill, height: source.height * fill)
                                .blur(radius: framing == .fit ? 16 : 0)
                                .brightness(framing == .fit ? -0.3 : 0)
                            if framing == .fit {
                                Image(uiImage: image)
                                    .resizable()
                                    .frame(width: source.width * fit, height: source.height * fit)
                            }
                        }
                        .frame(width: box.width, height: box.height)
                    }
                } else {
                    Text("No clips in this range").font(.footnote).foregroundStyle(.white.opacity(0.7))
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .animation(.snappy, value: ratio)
            .animation(.snappy, value: framing)
            .padding(.vertical, 8)
            .accessibilityLabel("Preview in \(ratio.rawValue), \(framing == .fit ? "fit" : "fill")")
    }
}
