import MainFrame
import Foundation
import os
import Photos
import PhotosUI
import SwiftData
import SwiftUI

/// What an import did. A handful of counts, so it stays the same size however many
/// items went in; only days that need the user's attention are listed.
struct ImportSummary: Sendable {
    enum Source: Sendable { case library, chosen }

    var source: Source
    var added = 0
    var replaced = 0
    /// Days that already had a clip and were left alone.
    var kept = 0
    /// Chosen items not used because another from the same day was preferred.
    var notUsed = 0
    /// Chosen items with no date taken, or dated after today.
    var undated = 0
    /// Chosen items that couldn't be read at all.
    var failedItems = 0
    /// Days in the range with no photo or video in the library (Auto Import only).
    var missingDays: [DayKey] = []
    /// Days whose clip was found but couldn't be copied, e.g. an iCloud original while offline.
    var failedDays: [DayKey] = []
    var wasStopped = false
    /// Only the photos the user shared with the app were searched.
    var isLimitedAccess = false
}

/// Chosen items, copied in and sorted onto days, waiting for the user to decide about
/// days that already have a clip. Nothing is in the calendar until `commit`.
struct PreparedBatch {
    struct Pick {
        let imported: MediaImporter.ImportedMedia
        let time: CaptureTime
    }

    var picks: [DayKey: Pick] = [:]
    var notUsed = 0
    var undated = 0
    var failedItems = 0
    var wasStopped = false
    /// Days among the picks that already have a clip.
    var filledDays: [DayKey] = []
    /// How many of those are in-app clips not yet saved to Photos, which replacing would lose.
    var onlyCopies = 0
}

/// Every way clips come in from the photo library: Auto Import by date, a batch the
/// user chooses (each placed by its date taken), and one item for a chosen day.
@MainActor
struct ImportService {
    typealias Progress = (_ done: Int, _ total: Int) -> Void

    enum AccessError: LocalizedError {
        case denied

        var errorDescription: String? {
            String(localized: "Auto Import needs access to your photo library. You can allow it in Settings.")
        }
    }

    let context: ModelContext
    private static let log = Logger(subsystem: "everyframe", category: "import")
    private var store: EntryStore { EntryStore(context: context) }

    // MARK: - Auto Import

    /// Asks for read access, needed before albums can be listed. Throws if refused.
    /// Returns whether access is limited to photos the user chose to share.
    func requestLibraryAccess() async throws -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw AccessError.denied }
        return status == .limited
    }

    /// Fills each empty day in `range` with the best photo or video taken that day,
    /// from the whole library or one album. Never replaces a clip. Stops early, keeping
    /// what's done, if the task is cancelled. Call `requestLibraryAccess` first.
    func importFromLibrary(
        range: ExportRange,
        source: LibrarySource,
        priority: MediaPriority,
        preferredMinute: Int,
        progress: Progress
    ) async throws -> ImportSummary {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { throw AccessError.denied }

        let today = DayKey.today
        let range = ExportRange(from: range.start, to: min(range.end, today))
        var summary = ImportSummary(source: .library, isLimitedAccess: status == .limited)

        let filled = try filledDays(in: range)
        let candidates = await LibraryScanner.candidates(in: range, from: source, timeZone: .current, dayStartsAt: AppSettings.dayStart)
        let picks = ImportPlanner.choose(
            from: candidates.filter { !filled.contains($0.day) },
            priority: priority,
            preferredMinute: preferredMinute
        )
        let days = range.days
        summary.kept = days.count { filled.contains($0) }
        summary.missingDays = days.filter { !filled.contains($0) && picks[$0] == nil }

        let ordered = picks.values.sorted { $0.day < $1.day }
        for (index, pick) in ordered.enumerated() {
            if Task.isCancelled {
                summary.wasStopped = true
                break
            }
            progress(index, ordered.count)
            do {
                let imported = try await MediaImporter.importAsset(withIdentifier: pick.id)
                // The file's own metadata knows the time zone it was taken in; the library doesn't.
                let time = await imported.captureTime()
                do {
                    try store.add(
                        .importMedia, day: pick.day, today: today,
                        kind: imported.kind, media: imported.media, displaySize: imported.displaySize,
                        capturedAt: time?.date ?? .now, timeZone: time?.timeZone ?? .current
                    )
                } catch {
                    MediaStore.deleteFiles(imported.media)
                    throw error
                }
                summary.added += 1
            } catch {
                Self.log.error("Auto Import failed for \(pick.day.string, privacy: .public): \(error.localizedDescription, privacy: .public)")
                summary.failedDays.append(pick.day)
            }
        }
        progress(ordered.count, ordered.count)
        return summary
    }

    // MARK: - Choose Photos

    /// Copies each chosen item in and keeps the best one per day taken. Nothing is added
    /// to the calendar yet, so the user can be asked before any day is replaced.
    func prepare(
        _ items: [PhotosPickerItem],
        priority: MediaPriority,
        preferredMinute: Int,
        progress: Progress
    ) async -> PreparedBatch {
        var batch = PreparedBatch()
        let today = DayKey.today

        for (index, item) in items.enumerated() {
            if Task.isCancelled {
                batch.wasStopped = true
                break
            }
            progress(index, items.count)

            let imported: MediaImporter.ImportedMedia
            do {
                imported = try await MediaImporter.importItem(item)
            } catch {
                batch.failedItems += 1
                continue
            }
            guard let time = await imported.captureTime(), time.day <= today else {
                MediaStore.deleteFiles(imported.media)
                batch.undated += 1
                continue
            }

            let new = PreparedBatch.Pick(imported: imported, time: time)
            guard let current = batch.picks[time.day] else {
                batch.picks[time.day] = new
                continue
            }
            // Only one item per day survives; the other copy is dropped straight away so
            // a large batch doesn't hold every file.
            batch.notUsed += 1
            if ImportPlanner.isPreferred(new.candidate, over: current.candidate, priority: priority, preferredMinute: preferredMinute) {
                MediaStore.deleteFiles(current.imported.media)
                batch.picks[time.day] = new
            } else {
                MediaStore.deleteFiles(imported.media)
            }
        }

        let existing = (try? entriesByDay()) ?? [:]
        let filled = batch.picks.keys.compactMap { existing[$0] }
        batch.filledDays = filled.compactMap(\.dayKey).sorted()
        batch.onlyCopies = filled.count { $0.isOnlyCopy }
        progress(items.count, items.count)
        return batch
    }

    /// Adds the batch to the calendar. Filled days are replaced only when the user said so.
    func commit(_ batch: PreparedBatch, replacingFilled: Bool) -> ImportSummary {
        var summary = ImportSummary(source: .chosen)
        summary.notUsed = batch.notUsed
        summary.undated = batch.undated
        summary.failedItems = batch.failedItems
        let today = DayKey.today

        for (day, pick) in batch.picks.sorted(by: { $0.key < $1.key }) {
            let imported = pick.imported
            do {
                if let existing = try store.entry(for: day) {
                    guard replacingFilled else {
                        MediaStore.deleteFiles(imported.media)
                        summary.kept += 1
                        continue
                    }
                    try store.replace(
                        existing, with: .importMedia, today: today,
                        kind: imported.kind, media: imported.media, displaySize: imported.displaySize,
                        capturedAt: pick.time.date, timeZone: pick.time.timeZone
                    )
                    summary.replaced += 1
                } else {
                    try store.add(
                        .importMedia, day: day, today: today,
                        kind: imported.kind, media: imported.media, displaySize: imported.displaySize,
                        capturedAt: pick.time.date, timeZone: pick.time.timeZone
                    )
                    summary.added += 1
                }
            } catch {
                MediaStore.deleteFiles(imported.media)
                summary.failedDays.append(day)
            }
        }
        return summary
    }

    /// Throws away the app's copies of a batch the user cancelled. Their originals are untouched.
    func discard(_ batch: PreparedBatch) {
        for pick in batch.picks.values {
            MediaStore.deleteFiles(pick.imported.media)
        }
    }

    // MARK: - One day

    /// Puts any photo or video on `day`, whatever its date taken. Replacing needs the
    /// user's confirmation first.
    func importItem(_ item: PhotosPickerItem, into day: DayKey, replacing: Bool) async throws {
        try await importMedia(into: day, replacing: replacing) { try await MediaImporter.importItem(item) }
    }

    /// Like `importItem`, for a library photo or video chosen in `DayPhotoPicker`.
    func importAsset(withIdentifier identifier: String, into day: DayKey, replacing: Bool) async throws {
        try await importMedia(into: day, replacing: replacing) { try await MediaImporter.importAsset(withIdentifier: identifier) }
    }

    private func importMedia(into day: DayKey, replacing: Bool, load: () async throws -> MediaImporter.ImportedMedia) async throws {
        let today = DayKey.today
        let existing = try store.entry(for: day)
        // Check first so a filled or future day never leaves an unused file behind.
        if existing != nil, replacing {
            try EntryRules.validateReplacement(.importMedia, for: day, today: today)
        } else {
            try EntryRules.validate(.importMedia, for: day, today: today, isFilled: existing != nil)
        }

        let imported = try await load()
        let time = await imported.captureTime()
        do {
            if let existing, replacing {
                try store.replace(
                    existing, with: .importMedia, today: today,
                    kind: imported.kind, media: imported.media, displaySize: imported.displaySize,
                    capturedAt: time?.date ?? .now, timeZone: time?.timeZone ?? .current
                )
            } else {
                try store.add(
                    .importMedia, day: day, today: today,
                    kind: imported.kind, media: imported.media, displaySize: imported.displaySize,
                    capturedAt: time?.date ?? .now, timeZone: time?.timeZone ?? .current
                )
            }
        } catch {
            MediaStore.deleteFiles(imported.media)
            throw error
        }
    }

    // MARK: - Private

    private func entriesByDay() throws -> [DayKey: Entry] {
        try context.fetch(FetchDescriptor<Entry>()).onePerDay()
    }

    private func filledDays(in range: ExportRange) throws -> Set<DayKey> {
        Set(try entriesByDay().keys.filter(range.contains))
    }
}

private extension PreparedBatch.Pick {
    var candidate: ImportCandidate<Int> {
        ImportCandidate(id: 0, day: time.day, kind: imported.kind, minuteOfDay: time.minuteOfDay)
    }
}

/// Where Auto Import looks: everything in the library, or one album.
nonisolated enum LibrarySource: Hashable, Sendable {
    case allPhotos
    case album(id: String)

    /// Stored as the album's identifier, or empty for all photos.
    init(storageString: String) {
        self = storageString.isEmpty ? .allPhotos : .album(id: storageString)
    }

    var storageString: String {
        switch self {
        case .allPhotos: ""
        case .album(let id): id
        }
    }
}

/// An album the user can import from.
nonisolated struct LibraryAlbum: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let count: Int
}

/// Finds what's in the photo library for a range of days. Needs read access.
nonisolated enum LibraryScanner {
    /// Favourites first, then the user's own albums by name. Empty albums are left out.
    @concurrent
    static func albums() async -> [LibraryAlbum] {
        var albums: [LibraryAlbum] = []
        func add(_ collections: PHFetchResult<PHAssetCollection>) {
            collections.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: nil).count
                guard count > 0 else { return }
                albums.append(LibraryAlbum(id: collection.localIdentifier, title: collection.localizedTitle ?? String(localized: "Untitled Album"), count: count))
            }
        }
        add(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil))
        let favourites = albums.count
        add(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil))
        albums[favourites...].sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return albums
    }

    /// Photos and videos taken in `range`, excluding screenshots and screen recordings.
    /// The library keeps only an absolute date, so the day is worked out in `timeZone`.
    /// Each day runs from `dayStartsAt` minutes after midnight to the same time next morning.
    @concurrent
    static func candidates(in range: ExportRange, from source: LibrarySource, timeZone: TimeZone, dayStartsAt: Int) async -> [ImportCandidate<String>] {
        func dayStart(_ day: DayKey) -> Date {
            day.startDate(in: timeZone).addingTimeInterval(TimeInterval(dayStartsAt * 60))
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
            dayStart(range.start) as NSDate,
            dayStart(range.end.adding(days: 1)) as NSDate,
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        // Oldest first: the planner keeps the first of two equal candidates, and the library
        // only gives times to the minute, so this makes ties go to the earlier capture.
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        var candidates: [ImportCandidate<String>] = []
        let assets: PHFetchResult<PHAsset>
        switch source {
        case .allPhotos:
            assets = PHAsset.fetchAssets(with: options)
        case .album(let id):
            // An album deleted since it was chosen finds nothing rather than everything.
            guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else {
                return []
            }
            assets = PHAsset.fetchAssets(in: album, options: options)
        }
        assets.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate,
                  !asset.mediaSubtypes.contains(.photoScreenshot),
                  !asset.mediaSubtypes.contains(.videoScreenRecording)
            else { return }
            let kind: MediaKind = if asset.mediaType == .video {
                .video
            } else if asset.mediaSubtypes.contains(.photoLive) {
                .livePhoto
            } else {
                .photo
            }
            let time = CaptureTime(date: date, timeZone: timeZone, dayStartsAt: dayStartsAt)
            candidates.append(ImportCandidate(id: asset.localIdentifier, day: time.day, kind: kind, minuteOfDay: time.minuteOfDay))
        }
        return candidates
    }
}
