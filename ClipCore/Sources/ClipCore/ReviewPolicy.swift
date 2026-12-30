/// When to show the system's rating prompt: once someone has collected a good run of
/// clips and made at least one video, so they've seen what the app is for. At most once
/// per app version; iOS also limits how often the prompt appears, whatever's asked.
public enum ReviewPolicy {
    /// About a month's worth, on any days.
    public static let minimumClips = 30
    public static let minimumExports = 1

    public static func shouldAsk(clipCount: Int, finishedExports: Int, lastAskedVersion: String?, currentVersion: String) -> Bool {
        clipCount >= minimumClips
            && finishedExports >= minimumExports
            && lastAskedVersion != currentVersion
    }
}
