import ClipCore
import Foundation
import SwiftData

/// The only way entries are created, so the one-entry-per-day rule can't be bypassed.
@MainActor
struct EntryStore {
    let context: ModelContext

    func entry(for day: DayKey) throws -> Entry? {
        let key = day.string
        var descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.day == key })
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
        context.insert(entry)
        try context.save()
        return entry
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
