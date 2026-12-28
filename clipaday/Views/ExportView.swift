import ClipCore
import SwiftData
import SwiftUI

/// Pick a range, clip length, shape and framing, then render one video.
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    @State private var playback = PreviewPlayback()
    @AppStorage(AppSettings.timestampYear) private var showsYear = true
    @AppStorage(AppSettings.timestampMonth) private var showsMonth = true
    @AppStorage(AppSettings.timestampDay) private var showsDay = true
    @AppStorage(AppSettings.timestampPosition) private var positionRaw = TimestampSettings.Position.bottomLeft.rawValue
    @AppStorage(AppSettings.timestampDayStyle) private var dayStyleRaw = TimestampSettings.DayStyle.short.rawValue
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
                        playback: playback,
                        isEmpty: items.isEmpty,
                        ratio: ratio,
                        framing: framing,
                        timestampPosition: timestamp.position
                    ) { day in
                        Caption(day: day, settings: timestamp, rangeKind: rangeKind)
                    }
                    .frame(maxWidth: .infinity)
                    .textCase(nil)
                    .listRowInsets(EdgeInsets())
                    .padding(.vertical, 8)
                }

                exportSection
                rangeSection
                clipLengthSection
                shapeSections
                framingSection
                timestampSection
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
            .task(id: PreviewKey(clips: items.map { "\($0.mediaPath)#\($0.quarterTurns)" }, clipLength: settings.clipLength, isAnimated: !reduceMotion)) {
                await playback.run(items, clipLength: settings.clipLength, isAnimated: !reduceMotion)
            }
            .task(id: items.map(\.mediaPath)) { await loadShortestDuration() }
            .onChange(of: settings) { resetResult() }
            .onChange(of: range) { resetResult() }
            .onChange(of: timestamp) { resetResult() }
            // A light tick for each choice. The slider ticks once per tenth of a second,
            // as its value only changes in whole steps.
            .sensoryFeedback(.selection, trigger: rangeKind)
            .sensoryFeedback(.selection, trigger: clipLength)
            .sensoryFeedback(.selection, trigger: ratio)
            .sensoryFeedback(.selection, trigger: framing)
            .sensoryFeedback(.selection, trigger: timestamp)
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

    private var timestampSection: some View {
        Section {
            Toggle("Year", isOn: $showsYear)
            Toggle("Month", isOn: $showsMonth)
            Toggle("Day", isOn: $showsDay)
            Picker("Day Style", selection: $dayStyleRaw) {
                ForEach(TimestampSettings.DayStyle.allCases, id: \.self) { style in
                    Text(dayExample(style)).tag(style.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!showsDay)
            Picker("Position", selection: $positionRaw) {
                Text("Top Left").tag(TimestampSettings.Position.topLeft.rawValue)
                Text("Top Right").tag(TimestampSettings.Position.topRight.rawValue)
                Text("Bottom Left").tag(TimestampSettings.Position.bottomLeft.rawValue)
                Text("Bottom Right").tag(TimestampSettings.Position.bottomRight.rawValue)
            }
            .disabled(!timestamp.isVisible)
        } header: {
            Text("Timestamp")
        } footer: {
            Text(timestamp.isVisible
                ? "The month and year go on top, with the day underneath."
                : "No date is shown on the clips.")
        }
    }

    /// The day as each style would write it, for the first day in the range.
    private func dayExample(_ style: TimestampSettings.DayStyle) -> String {
        var example = timestamp
        example.dayStyle = style
        example.showsDay = true
        return Caption(day: range.start, settings: example, rangeKind: rangeKind)?.day ?? ""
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
            showsYear: showsYear,
            showsMonth: showsMonth,
            showsDay: showsDay,
            position: TimestampSettings.Position(rawValue: positionRaw) ?? .bottomLeft,
            dayStyle: TimestampSettings.DayStyle(rawValue: dayStyleRaw) ?? .short
        )
    }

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
        // Dates are worked out here rather than in `items`, which is read on every redraw.
        let timestamp = timestamp
        let rangeKind = rangeKind
        let items = items.map { item in
            var item = item
            item.caption = Caption(day: item.day, settings: timestamp, rangeKind: rangeKind)
            return item
        }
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
}

private struct PreviewKey: Equatable {
    let clips: [String]
    let clipLength: Double
    let isAnimated: Bool
}
