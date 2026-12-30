import Foundation

/// When the app's own caches (rendered clips, clip sounds, Openings and Endings, finished
/// videos, clips fetched from Photos) are trimmed. Everything in them can be made again,
/// so trimming only costs time on the next export.
public enum CachePolicy {
    /// A cached file not used for this long is removed.
    public static let unusedLimit: TimeInterval = 30 * 24 * 60 * 60
    /// A half-written file (an export or render that was interrupted) is removed after this.
    public static let partialLimit: TimeInterval = 24 * 60 * 60

    /// Whether a file last used at `lastUsed` should go. `isPartial` is a render that never
    /// finished, which nothing will read.
    public static func shouldTrim(lastUsed: Date, isPartial: Bool, now: Date) -> Bool {
        now.timeIntervalSince(lastUsed) > (isPartial ? partialLimit : unusedLimit)
    }

    /// Unfinished renders are written under a `.partial.` name and renamed once done.
    public static func isPartial(fileName: String) -> Bool {
        fileName.contains(".partial.")
    }
}
