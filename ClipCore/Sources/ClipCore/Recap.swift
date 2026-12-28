/// The looping preview on the calendar: the most recent clips, played oldest first.
public enum Recap {
    /// How many clips the preview plays at most.
    public static let length = 30
    /// Below this there's too little for a preview to be worth the space.
    public static let minimumClips = 7

    /// The latest `length` filled days up to `today`, oldest first, so the loop plays
    /// forwards to the most recent. Empty when there are fewer than `minimumClips`.
    public static func days(from filled: some Sequence<DayKey>, today: DayKey) -> [DayKey] {
        let recent = Set(filled).filter { $0 <= today }.sorted().suffix(length)
        return recent.count >= minimumClips ? Array(recent) : []
    }
}
