import Foundation
import SwiftData

/// Fills in `Entry.hasAudio` for entries that haven't been checked: ones made before clip
/// sound existed, new captures and imports, and clips that arrive by sync.
@MainActor
enum AudioScanner {
    /// Only reads files already on this device, so it never downloads a whole iCloud
    /// library at launch. Others are checked when their day is opened.
    static func scan(_ entries: [Entry], in context: ModelContext) async {
        var changed = false
        for entry in entries where entry.hasAudio == nil {
            guard !Task.isCancelled else { break }
            guard let path = entry.soundPath else {
                entry.hasAudio = false
                changed = true
                continue
            }
            guard let url = try? MediaStore.url(for: path), MediaStore.isOnDevice(url) else { continue }
            entry.hasAudio = await MediaInspector.hasAudio(at: url)
            changed = true
        }
        if changed { try? context.save() }
    }
}
