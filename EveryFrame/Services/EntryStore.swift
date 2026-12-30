import MainFrame
import Foundation
import SwiftData

/// The only way entries are created, so the one-entry-per-day rule can't be bypassed.
@MainActor
struct EntryStore {
    let context: ModelContext

    func entry(for day: DayKey) throws -> Entry? {
        let key = day.string
        // Sorted so a day duplicated by sync gives the same entry every screen shows.
        var descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.day == key }, sortBy: Entry.preferredOrder)
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Checks the rules, then inserts and saves. Throws `EntryRules.Violation` if the
    /// day is taken, in the future, or (for captures) not today.
    @discardableResult
    func add(
        _ action: EntryRules.Action,
        day: DayKey,
        today: DayKey,
        kind: MediaKind,
        media: StoredMedia,
        displaySize: DisplaySize,
        capturedAt: Date = .now,
        timeZone: TimeZone = .current
    ) throws -> Entry {
        let isFilled = try entry(for: day) != nil
        try EntryRules.validate(action, for: day, today: today, isFilled: isFilled)

        let entry = Entry(
            day: day,
            capturedAt: capturedAt,
            timeZone: timeZone,
            kind: kind,
            origin: action == .capture ? .inApp : .imported,
            media: media,
            displaySize: displaySize
        )
        if kind == .photo { entry.hasAudio = false }
        context.insert(entry)
        try context.save()
        return entry
    }

    /// Swaps an entry's clip in place, keeping its day. The old files are removed only
    /// after the new ones are saved, so a failure can't lose both. Callers must have the
    /// user's explicit confirmation first.
    func replace(
        _ entry: Entry,
        with action: EntryRules.Action,
        today: DayKey,
        kind: MediaKind,
        media: StoredMedia,
        displaySize: DisplaySize,
        capturedAt: Date = .now,
        timeZone: TimeZone = .current
    ) throws {
        guard let day = entry.dayKey else { throw EntryRules.Violation.futureDay }
        try EntryRules.validateReplacement(action, for: day, today: today)

        let oldMedia = entry.storedMedia
        entry.capturedAt = capturedAt
        entry.timeZoneIdentifier = timeZone.identifier
        entry.kindRaw = kind.rawValue
        entry.originRaw = (action == .capture ? Origin.inApp : .imported).rawValue
        entry.exportedAt = nil
        entry.mediaPath = media.mediaPath
        entry.pairedVideoPath = media.pairedVideoPath
        entry.displayWidth = displaySize.width
        entry.displayHeight = displaySize.height
        // A rotation chosen for the old clip says nothing about the new one.
        entry.quarterTurns = 0
        // Nor does its sound: checked again for the new file, and back to full.
        entry.hasAudio = kind == .photo ? false : nil
        entry.soundLevel = .full
        // A moment chosen in the old clip doesn't exist in the new one.
        entry.momentStart = nil
        try context.save()

        MediaStore.deleteFiles(oldMedia)
    }

    /// Removes the entry and the app's copy of its files. Callers must have the user's
    /// explicit confirmation first: for unexported in-app clips this is the only copy.
    func delete(_ entry: Entry) throws {
        let media = entry.storedMedia
        context.delete(entry)
        try context.save()
        MediaStore.deleteFiles(media)
    }

    /// Removes many entries with one save, then their files. The same confirmation rule
    /// applies as for one.
    func delete(_ entries: [Entry]) throws {
        let media = entries.map(\.storedMedia)
        entries.forEach(context.delete)
        try context.save()
        media.forEach(MediaStore.deleteFiles)
    }
}

extension EntryRules.Violation: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .dayAlreadyFilled: "This day already has a clip."
        case .futureDay: "You can't add a clip to a day that hasn't happened yet."
        case .captureNotToday: "In-app capture is only for today. Import a photo or video for past days."
        }
    }
}
