import Foundation
import SwiftData

/// Fills in `Entry.hasAudio` for entries that haven't been checked: ones made before clip
/// sound existed, new captures and imports, and clips that arrive by sync.
@MainActor
enum AudioScanner {
    /// Only reads files already on this device, so it never downloads a whole iCloud
    /// library at launch. Others are checked when their day is opened.
    static func scan(_ entries: [Entry], in context: ModelContext) async {
        recheckOnce(entries, in: context)
        var changed = false
        for entry in entries where entry.hasAudio == nil {
            guard !Task.isCancelled else { break }
            guard let path = entry.soundPath else {
                entry.hasAudio = false
                changed = true
                continue
            }
            guard let url = try? MediaStore.url(for: path), MediaStore.isOnDevice(url) else { continue }
            // Unreadable for now: left unchecked, to try again later.
            guard let hasAudio = await MediaInspector.hasAudio(at: url) else { continue }
            entry.hasAudio = hasAudio
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Earlier versions marked a clip silent whenever its file couldn't be read, such as
    /// while it moved into iCloud at launch, and never looked again. Once, every clip
    /// marked silent that has a sound file is checked again.
    private static func recheckOnce(_ entries: [Entry], in context: ModelContext) {
        let key = "audioRecheckedAfterReadFix"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for entry in entries where entry.hasAudio == false && entry.soundPath != nil {
            entry.hasAudio = nil
        }
        try? context.save()
        UserDefaults.standard.set(true, forKey: key)
    }
}
