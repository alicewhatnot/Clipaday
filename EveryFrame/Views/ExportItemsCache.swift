import MainFrame
import Foundation

/// The export screen's clips and their layout, kept between redraws. The screen redraws
/// for every step of a drag on the Timeline (its settings live there), and building the
/// clips for a year, or laying out the Opening, Days and Ending, on each of those was
/// what made dragging stutter. Both are only rebuilt when something they use changes.
@MainActor
final class ExportItemsCache {
    /// What an entry contributes to its clip; a change to any of it rebuilds the list.
    private struct EntryKey: Equatable {
        let day: String
        let mediaPath: String
        let pairedVideoPath: String?
        let quarterTurns: Int
        let sound: SoundLevel
        let hasAudio: Bool?
        let momentStart: Double?
        let capturedAt: Date
    }

    private struct ComposedKey: Equatable {
        let music: MusicSettings
        let clipLength: Double
        let version: Int
        let day: DayKey
    }

    private var entryKeys: [EntryKey] = []
    private var range: ExportRange?
    private(set) var items: [ExportItem] = []
    /// Goes up whenever `items` changes, so views can key their work on one number
    /// rather than on every clip.
    private(set) var version = 0

    private var composedKey: ComposedKey?
    private var composedValue: ExportComposer.Result?

    /// Brings `items` up to date. Cheap when nothing changed: a comparison, no files.
    func refresh(entries: [Entry], range: ExportRange) {
        let keys = entries.map {
            EntryKey(
                day: $0.day, mediaPath: $0.mediaPath, pairedVideoPath: $0.pairedVideoPath,
                quarterTurns: $0.quarterTurns, sound: $0.soundLevel, hasAudio: $0.hasAudio,
                momentStart: $0.momentStart, capturedAt: $0.capturedAt
            )
        }
        guard keys != entryKeys || range != self.range else { return }
        entryKeys = keys
        self.range = range
        items = Self.build(entries: entries, range: range)
        version += 1
    }

    func composed(music: MusicSettings, clipLength: Double, day: DayKey) -> ExportComposer.Result {
        let key = ComposedKey(music: music, clipLength: clipLength, version: version, day: day)
        if key == composedKey, let composedValue { return composedValue }
        let value = ExportComposer.compose(music: music, clipLength: clipLength, items: items, day: day)
        composedKey = key
        composedValue = value
        return value
    }

    private static func build(entries: [Entry], range: ExportRange) -> [ExportItem] {
        // One clip per day, even if sync has briefly left two for a day.
        entries.onePerDay().values.sorted { $0.day < $1.day }.compactMap { entry in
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
                hasAudio: entry.hasAudio != false,
                momentStart: entry.kind == .photo ? nil : entry.momentStart
            )
        }
    }
}
