import ClipCore
import PhotosUI
import SwiftData
import SwiftUI

/// Every way of bringing clips in from the photo library, on one page like Settings.
struct ImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @AppStorage(AppSettings.importPriority) private var priorityRaw = MediaPriority.default.storageString
    @AppStorage(AppSettings.importPreferredMinutes) private var preferredMinutes = ImportPlanner.defaultPreferredMinute
    @AppStorage(AppSettings.importUsesPreferredTime) private var usesPreferredTime = false
    @State private var plusAsk: [PlusFeature]?
    @AppStorage(AppSettings.importSource) private var sourceRaw = ""

    @State private var rangeKind: ExportRange.Kind = .month
    @State private var customStart = DayKey.today.adding(days: -6).startDate(in: .current)
    /// Where the week, month or year starts: the current one's first day until chosen.
    @State private var periodStart = Self.defaultStart(for: .month)
    @State private var customEnd = Date.now

    @State private var chosenItems: [PhotosPickerItem] = []
    @State private var pendingBatch: PreparedBatch?
    @State private var isConfirmingBatch = false

    // From `DayKey.today`, not `.now`: after midnight but before the day start, it's still yesterday.
    @State private var singleDay = DayKey.today.startDate(in: .current)
    @State private var singleItem: PhotosPickerItem?
    /// The system picker, when "Browse All Photos" is chosen in the day's own picker.
    @State private var isPickingSingle = false
    /// Photos from around the chosen day, which opens first.
    @State private var isPickingFromDay = false
    @State private var singleDayToReplace: Entry?
    @State private var isReplacingSingle = false

    @State private var progress: ImportProgress?
    @State private var work: Task<Void, Never>?
    @State private var summary: ImportSummary?
    @State private var isAccessDenied = false
    /// Albums to offer, once access is granted; the source sheet shows while set.
    @State private var sourceChoice: SourceChoice?
    @State private var isConfirmingStop = false
    @State private var errorMessage: String?

    private var service: ImportService { ImportService(context: modelContext) }
    private var priority: MediaPriority { MediaPriority(storageString: priorityRaw) }
    private var isWorking: Bool { work != nil }

    var body: some View {
        NavigationStack {
            Form {
                if let progress {
                    progressSection(progress)
                }
                if let summary {
                    ImportSummarySection(summary: summary)
                }
                autoImportSection
                choosePhotosSection
                preferenceSection
                singleDaySection
            }
            // Always editing, so the media order shows drag handles. Only that list has
            // onMove, so no other row changes.
            .environment(\.editMode, .constant(.active))
            .disabled(pendingBatch != nil)
            .canvasFormBackground()
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(isWorking || pendingBatch != nil)
                }
            }
            // Swiping away mid-import asks first; while a batch waits on its own
            // confirmation, that alert is already on screen.
            .confirmsDismissal(when: isWorking || pendingBatch != nil) {
                if isWorking { isConfirmingStop = true }
            }
            .alert("Stop Importing?", isPresented: $isConfirmingStop) {
                Button("Stop and Close", role: .destructive) {
                    work?.cancel()
                    dismiss()
                }
                Button("Keep Importing", role: .cancel) {}
            } message: {
                Text("Clips already added stay. The rest aren't imported.")
            }
            // A light tick for each choice: the range, and reordering the media types.
            .sensoryFeedback(.selection, trigger: rangeKind)
            .sensoryFeedback(.selection, trigger: priorityRaw)
            .onChange(of: chosenItems) { _, items in
                guard !items.isEmpty else { return }
                chosenItems = []
                prepareChosen(items)
            }
            .alert(
                batchReplaceTitle,
                isPresented: $isConfirmingBatch,
                presenting: pendingBatch
            ) { batch in
                Button("Replace \(batch.filledDays.count) Days", role: .destructive) { commit(replacingFilled: true) }
                Button("Keep Existing Clips") { commit(replacingFilled: false) }
                Button("Cancel Import", role: .cancel) { cancelBatch() }
            } message: { batch in
                Text(batchReplaceMessage(batch))
            }
            .alert(
                "Replace This Day's Clip?",
                isPresented: $isReplacingSingle,
                presenting: singleDayToReplace
            ) { _ in
                Button("Choose a Replacement") { isPickingFromDay = true }
                Button("Cancel", role: .cancel) { singleDayToReplace = nil }
            } message: { entry in
                Text("The current clip will be removed once the new one is saved. \(DayView.copyNote(for: entry))")
            }
            .sheet(isPresented: $isPickingFromDay) {
                DayPhotoPicker(day: DayKey(date: singleDay, timeZone: .current)) { choice in
                    switch choice {
                    case .asset(let identifier):
                        importSingle { try await service.importAsset(withIdentifier: identifier, into: $0, replacing: $1) }
                    case .browseAll:
                        // After the sheet has gone, as one sheet can't open over a closing one.
                        Task {
                            try? await Task.sleep(for: .milliseconds(500))
                            isPickingSingle = true
                        }
                    }
                }
            }
            .photosPicker(
                isPresented: $isPickingSingle,
                selection: $singleItem,
                matching: .any(of: [.images, .videos, .livePhotos]),
                preferredItemEncoding: .current,
                // Names the library item, so it can be kept as a reference rather than copied.
                photoLibrary: .shared()
            )
            .onChange(of: singleItem) { _, item in
                guard let item else { return }
                importSingle(item)
            }
            .sheet(item: $sourceChoice) { choice in
                LibrarySourceSheet(
                    choice: choice,
                    selection: $sourceRaw,
                    rangeText: rangeDescription,
                    dayCountText: dayCountText(autoRange.dayCount)
                ) { source in
                    sourceChoice = nil
                    importFromLibrary(source: source)
                }
            }
            .alert(
                "Couldn't Import",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
                actions: { Button("OK", role: .cancel) {} },
                message: { Text(errorMessage ?? "") }
            )
            #if DEBUG
            .onAppear {
                // `-autoImport week|month|year` runs Auto Import straight away.
                guard DebugLaunch.once("import") else { return }
                if let raw = UserDefaults.standard.string(forKey: "autoImport"), let kind = ExportRange.Kind(rawValue: raw), work == nil {
                    rangeKind = kind
                    periodStart = Self.defaultStart(for: kind)
                    // `-autoImportStart yyyy-MM-dd` picks the starting day.
                    if let start = UserDefaults.standard.string(forKey: "autoImportStart").flatMap(DayKey.init) {
                        periodStart = start.startDate(in: .current)
                    }
                    importFromLibrary(source: LibrarySource(storageString: sourceRaw))
                }
                // `-importLivePhotoTo yyyy-MM-dd` puts the library's first Live Photo on that day.
                if let day = UserDefaults.standard.string(forKey: "importLivePhotoTo").flatMap(DayKey.init) {
                    let options = PHFetchOptions()
                    options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoLive.rawValue)
                    if let asset = PHAsset.fetchAssets(with: .image, options: options).firstObject {
                        Task { try? await service.importAsset(withIdentifier: asset.localIdentifier, into: day, replacing: false) }
                    }
                }
            }
            #endif
        }
    }

    // MARK: - Sections

    private var autoImportSection: some View {
        Section {
            Picker("Range", selection: Binding(
                get: { rangeKind },
                set: { kind in
                    rangeKind = kind
                    periodStart = Self.defaultStart(for: kind)
                }
            )) {
                Text("Week").tag(ExportRange.Kind.week)
                Text("Month").tag(ExportRange.Kind.month)
                Text("Year").tag(ExportRange.Kind.year)
                Text("Custom").tag(ExportRange.Kind.custom)
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            .plusPrompt($plusAsk)

            if rangeKind == .custom {
                DatePicker("From", selection: $customStart, in: ...Date.now, displayedComponents: .date)
                    // To never comes before From: moving From past it takes To along.
                    .onChange(of: customStart) { _, from in
                        if customEnd < from { customEnd = from }
                    }
                DatePicker("To", selection: $customEnd, in: min(customStart, .now)...Date.now, displayedComponents: .date)
            } else {
                DatePicker("Starting", selection: $periodStart, in: ...Date.now, displayedComponents: .date)
            }

            LabeledContent(rangeDescription, value: dayCountText(autoRange.dayCount))

            // Here as well as in Settings, so it's plain that late-night photos can count
            // as the day before.
            DayStartPicker()

            Button("Import from Library…", systemImage: "photo.stack") { chooseSource() }
                .disabled(isWorking)
        } header: {
            Text("Auto Import")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if rangeKind == .custom, !PlusStore.shared.isUnlocked {
                    Text("\(Image(systemName: PlusMark.symbol)) A custom range is part of Plus. You can pick the days and see how many there are; importing them needs Plus.")
                }
                DateTakenNote()
                Text("Finds a clip for each empty day. Uses the day range specified.")
                if isAccessDenied {
                    Button("Allow Photo Access in Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.footnote)
                }
            }
        }
    }

    private var choosePhotosSection: some View {
        Section {
            PhotosPicker(
                selection: $chosenItems,
                matching: .any(of: [.images, .videos, .livePhotos]),
                preferredItemEncoding: .current,
                // Names the library item, so it can be kept as a reference rather than copied.
                photoLibrary: .shared()
            ) {
                Label("Choose Photos and Videos", systemImage: "checkmark.circle")
            }
            .disabled(isWorking)
        } header: {
            Text("Choose Photos")
        } footer: {
            DateTakenNote()
        }
    }

    private var preferenceSection: some View {
        Section {
            ForEach(priority.order, id: \.self) { kind in
                Label(kind.pluralTitle, systemImage: kind.systemImage)
            }
            .onMove { source, destination in
                var order = priority.order
                order.move(fromOffsets: source, toOffset: destination)
                priorityRaw = MediaPriority(order: order).storageString
            }
            Toggle(isOn: closestToTime) {
                PlusLabel("Closest to a Time")
            }
            .plusPrompt($plusAsk)
            if closestToTime.wrappedValue {
                DatePicker("Time", selection: preferredTime, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("When a Day Has More Than One")
        } footer: {
            Text(closestToTime.wrappedValue
                 ? "Drag to choose which kind is used first. Among those, the one taken closest to this time is used, say a lunchtime clip over a late-night one. Applies to Auto Import and Choose Photos."
                 : "Drag to choose which kind is used first. Among those, the first one taken that day is used. Applies to Auto Import and Choose Photos.")
        }
    }

    private var singleDaySection: some View {
        Section {
            DatePicker("Day", selection: $singleDay, in: ...Date.now, displayedComponents: .date)
            Button("Choose Photo or Video", systemImage: "photo.on.rectangle") { chooseForSingleDay() }
                .disabled(isWorking)
        } header: {
            Text("Add to One Day")
        } footer: {
            Text("Opens on the photos taken that day, with nearby days around them. Browse All Photos to use one from any time.")
        }
    }

    private func progressSection(_ progress: ImportProgress) -> some View {
        Section {
            if progress.total == 0 {
                LabeledContent(progress.title) { ProgressView() }
            } else {
                ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                    Text(progress.title)
                } currentValueLabel: {
                    Text("\(progress.done) of \(progress.total)")
                }
            }
            Button("Stop") { work?.cancel() }
        } footer: {
            BackgroundWorkHint()
        }
    }

    // MARK: - Actions

    /// Asks for access if needed, then offers the whole library or an album to confirm.
    private func chooseSource() {
        // A custom range can be set up and counted, but importing it is part of Plus.
        if !PlusStore.shared.isUnlocked, !PlusPolicy.importFeatures(period: rangeKind).isEmpty {
            plusAsk = PlusPolicy.importFeatures(period: rangeKind)
            return
        }
        isAccessDenied = false
        Task {
            do {
                let isLimited = try await service.requestLibraryAccess()
                let albums = await LibraryScanner.albums()
                // A remembered album that's gone falls back to all photos.
                if case .album(let id) = LibrarySource(storageString: sourceRaw), !albums.contains(where: { $0.id == id }) {
                    sourceRaw = ""
                }
                sourceChoice = SourceChoice(albums: albums, isLimited: isLimited)
            } catch {
                isAccessDenied = true
            }
        }
    }

    private func importFromLibrary(source: LibrarySource) {
        isAccessDenied = false
        let range = autoRange
        let priority = priority
        let minute = effectivePreferredMinute
        run(String(localized: "Importing from your library…")) { report in
            do {
                _ = try await service.requestLibraryAccess()
                summary = try await service.importFromLibrary(range: range, source: source, priority: priority, preferredMinute: minute, progress: report)
            } catch ImportService.AccessError.denied {
                isAccessDenied = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func prepareChosen(_ items: [PhotosPickerItem]) {
        let priority = priority
        let minute = effectivePreferredMinute
        run(String(localized: "Reading photos…")) { report in
            let batch = await service.prepare(items, priority: priority, preferredMinute: minute, progress: report)
            if batch.wasStopped {
                service.discard(batch)
            } else if batch.filledDays.isEmpty {
                summary = service.commit(batch, replacingFilled: false)
            } else {
                pendingBatch = batch
                isConfirmingBatch = true
            }
        }
    }

    private func commit(replacingFilled: Bool) {
        guard let batch = pendingBatch else { return }
        pendingBatch = nil
        summary = service.commit(batch, replacingFilled: replacingFilled)
    }

    private func cancelBatch() {
        guard let batch = pendingBatch else { return }
        pendingBatch = nil
        service.discard(batch)
    }

    private func chooseForSingleDay() {
        let day = DayKey(date: singleDay, timeZone: .current)
        if let entry = try? EntryStore(context: modelContext).entry(for: day) {
            singleDayToReplace = entry
            isReplacingSingle = true
        } else {
            singleDayToReplace = nil
            isPickingFromDay = true
        }
    }

    private func importSingle(_ item: PhotosPickerItem) {
        importSingle { try await service.importItem(item, into: $0, replacing: $1) }
    }

    /// Imports into the chosen day with `load(day, replacing)`, then shows the summary.
    private func importSingle(_ load: @escaping (DayKey, Bool) async throws -> Void) {
        let day = DayKey(date: singleDay, timeZone: .current)
        let replacing = singleDayToReplace != nil
        run(String(localized: "Importing…")) { _ in
            defer {
                singleItem = nil
                singleDayToReplace = nil
            }
            do {
                try await load(day, replacing)
                var result = ImportSummary(source: .chosen)
                if replacing { result.replaced = 1 } else { result.added = 1 }
                summary = result
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Runs one import at a time, showing its progress and letting it be stopped.
    private func run(_ title: String, _ operation: @escaping (@escaping ImportService.Progress) async -> Void) {
        summary = nil
        progress = ImportProgress(title: title)
        let endBackgroundWork = BackgroundWork.begin("Import")
        work = Task {
            await operation { done, total in
                progress = ImportProgress(title: title, done: done, total: total)
            }
            progress = nil
            work = nil
            endBackgroundWork()
        }
    }

    // MARK: - Text

    private var autoRange: ExportRange {
        let today = DayKey.today
        guard rangeKind == .custom else {
            // Like Export: a week, month or year from the chosen day, never past today.
            let start = min(DayKey(date: periodStart, timeZone: .current), today)
            return .make(rangeKind, starting: start, customEnd: today, today: today)
        }
        let start = min(DayKey(date: customStart, timeZone: .current), today)
        let end = min(DayKey(date: customEnd, timeZone: .current), today)
        return ExportRange(from: start, to: end)
    }

    private static func defaultStart(for kind: ExportRange.Kind) -> Date {
        let today = DayKey.today
        let start = ExportRange.importStart(for: kind, today: today, firstWeekday: Calendar.current.firstWeekday) ?? today
        return start.startDate(in: .current)
    }

    private var rangeDescription: String {
        let range = autoRange
        let start = range.start.startDate(in: .current)
        let startText = start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        if range.end == DayKey.today {
            return String(localized: "\(startText) to today")
        }
        return String(localized: "\(startText) to \(range.end.startDate(in: .current).formatted(.dateTime.day().month(.wide).year()))")
    }

    private func dayCountText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 day") : String(localized: "\(count) days")
    }

    private var batchReplaceTitle: String {
        let count = pendingBatch?.filledDays.count ?? 0
        return count == 1 ? String(localized: "Replace 1 Day?") : String(localized: "Replace \(count) Days?")
    }

    private func batchReplaceMessage(_ batch: PreparedBatch) -> String {
        let filled = batch.filledDays.count
        var text = filled == 1
            ? String(localized: "1 of the days these were taken on already has a clip.")
            : String(localized: "\(filled) of the days these were taken on already have a clip.")
        if batch.onlyCopies > 0 {
            text += " " + String(localized: "\(batch.onlyCopies) of those were taken in the app and haven't been saved to Photos, so they'd be gone for good.")
        }
        return text
    }

    /// The time imports aim for, or nil for the first taken. Plus only: if it lapses,
    /// the switch is ignored rather than kept.
    private var effectivePreferredMinute: Int? {
        usesPreferredTime && PlusStore.shared.isUnlocked ? preferredMinutes : nil
    }

    /// Closest to a Time, shown off without Plus whatever was saved. Turning it on
    /// without Plus asks, and it stays off.
    private var closestToTime: Binding<Bool> {
        Binding {
            usesPreferredTime && PlusStore.shared.isUnlocked
        } set: { isOn in
            if isOn && !PlusStore.shared.isUnlocked {
                plusAsk = [.importPreferredTime]
                return
            }
            usesPreferredTime = isOn
        }
    }

    private var preferredTime: Binding<Date> {
        Binding {
            let time = ReminderTime(minutesSinceMidnight: preferredMinutes)
            return Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            preferredMinutes = (parts.hour ?? 14) * 60 + (parts.minute ?? 0)
        }
    }
}

private struct SourceChoice: Identifiable {
    let id = UUID()
    let albums: [LibraryAlbum]
    let isLimited: Bool
}

/// The second step of Auto Import: where to look, and a last check before anything is added.
private struct LibrarySourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let choice: SourceChoice
    @Binding var selection: String
    let rangeText: String
    let dayCountText: String
    let onImport: (LibrarySource) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Import From", selection: $selection) {
                        Label("All Photos", systemImage: "photo.on.rectangle").tag("")
                        ForEach(choice.albums) { album in
                            // Not LabeledContent: `labelsHidden()` on the picker would hide
                            // its label too, leaving only the count.
                            HStack {
                                Label(album.title, systemImage: "rectangle.stack")
                                Spacer()
                                Text(album.count, format: .number)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(album.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Import From")
                } footer: {
                    if choice.isLimited {
                        Text("The app can only see the photos you've shared with it. Allow full access in Settings to choose from your whole library.")
                    } else if choice.albums.isEmpty {
                        Text("You don't have any albums, so Auto Import will look through all your photos.")
                    }
                }

                Section {
                    LabeledContent(rangeText, value: dayCountText)
                } footer: {
                    Text("Finds one photo or video for each empty day, by the date it was taken. Days that already have a clip aren't changed.")
                }
            }
            .canvasFormBackground()
            .navigationTitle("Auto Import")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: selection)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") { onImport(LibrarySource(storageString: selection)) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ImportProgress {
    var title: String
    var done = 0
    var total = 0
}

/// Says plainly that the day comes from the photo's own date, not from where it's added.
private struct DateTakenNote: View {
    var body: some View {
        Label("Uses the date each photo or video was taken", systemImage: "calendar.badge.clock")
            .font(.footnote.weight(.semibold))
    }
}

/// The result of an import: a few counts, and the days that need attention, grouped
/// into runs and folded away so a year-long import still fits.
private struct ImportSummarySection: View {
    let summary: ImportSummary

    var body: some View {
        Section {
            row("Added", summary.added, systemImage: "checkmark.circle")
            if summary.replaced > 0 {
                row("Replaced", summary.replaced, systemImage: "arrow.triangle.2.circlepath")
            }
            if summary.kept > 0 {
                row("Already had a clip", summary.kept, systemImage: "calendar")
            }
            if summary.notUsed > 0 {
                row("Not used, same day as another", summary.notUsed, systemImage: "square.stack")
            }
            if summary.undated > 0 {
                row("No date taken", summary.undated, systemImage: "calendar.badge.exclamationmark")
            }
            if summary.failedItems > 0 {
                row("Couldn't be read", summary.failedItems, systemImage: "exclamationmark.circle")
            }
            if !summary.missingDays.isEmpty {
                DayRunsDisclosure(
                    title: dayText(summary.missingDays.count, one: "1 day with nothing to import", other: "days with nothing to import"),
                    systemImage: "calendar.badge.minus",
                    days: summary.missingDays
                )
            }
            if !summary.failedDays.isEmpty {
                DayRunsDisclosure(
                    title: dayText(summary.failedDays.count, one: "1 day couldn't be copied", other: "days couldn't be copied"),
                    systemImage: "icloud.slash",
                    days: summary.failedDays
                )
            }
        } header: {
            Text(summary.wasStopped ? "Import Stopped" : "Import Finished")
        } footer: {
            if summary.isLimitedAccess {
                Text("Only the photos you've shared with the app were searched. Allow full access in Settings to search your whole library.")
            } else if !summary.failedDays.isEmpty {
                Text("Clips stored only in iCloud need a connection to copy. Try those days again later.")
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ count: Int, systemImage: String) -> some View {
        LabeledContent {
            Text(count, format: .number)
        } label: {
            Label(title, systemImage: systemImage)
        }
    }

    private func dayText(_ count: Int, one: String.LocalizationValue, other: String) -> String {
        count == 1 ? String(localized: one) : "\(count.formatted()) \(other)"
    }
}

private struct DayRunsDisclosure: View {
    let title: String
    let systemImage: String
    let days: [DayKey]

    var body: some View {
        DisclosureGroup {
            ForEach(ExportRange.runs(of: days), id: \.self) { run in
                LabeledContent(text(for: run), value: run.dayCount > 1 ? "\(run.dayCount) days" : "")
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
    }

    private func text(for run: ExportRange) -> String {
        let thisYear = DayKey.today.year
        func format(_ day: DayKey) -> String {
            let date = day.startDate(in: .current)
            return day.year == thisYear
                ? date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                : date.formatted(.dateTime.day().month(.abbreviated).year())
        }
        return run.start == run.end ? format(run.start) : "\(format(run.start)) – \(format(run.end))"
    }
}
