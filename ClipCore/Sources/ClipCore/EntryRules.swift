/// The one-entry-per-day rules. CloudKit can't enforce uniqueness, so every
/// insert goes through these checks instead.
public enum EntryRules {
    public enum Action: Hashable, Sendable {
        case capture
        case importMedia
    }

    public enum Violation: Error, Equatable, Sendable {
        case dayAlreadyFilled
        case futureDay
        /// Capturing in-app is only for today; past days are backfilled by importing.
        case captureNotToday
    }

    /// Ways to add a clip to `day`. A filled day has none: it must be replaced instead.
    public static func allowedActions(for day: DayKey, today: DayKey, isFilled: Bool) -> Set<Action> {
        guard !isFilled else { return [] }
        return replacementActions(for: day, today: today)
    }

    /// Ways to swap a filled day's clip for a new one. The same as adding,
    /// except the day being taken is expected.
    public static func replacementActions(for day: DayKey, today: DayKey) -> Set<Action> {
        guard day <= today else { return [] }
        return day == today ? [.capture, .importMedia] : [.importMedia]
    }

    public static func validate(_ action: Action, for day: DayKey, today: DayKey, isFilled: Bool) throws(Violation) {
        if isFilled { throw .dayAlreadyFilled }
        if day > today { throw .futureDay }
        if action == .capture, day != today { throw .captureNotToday }
    }

    /// Checks a replacement. The day is already filled by the entry being replaced,
    /// so only the timing rules apply.
    public static func validateReplacement(_ action: Action, for day: DayKey, today: DayKey) throws(Violation) {
        try validate(action, for: day, today: today, isFilled: false)
    }
}
