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

    /// What can be done with `day`. Replacing a filled day is Phase 1.
    public static func allowedActions(for day: DayKey, today: DayKey, isFilled: Bool) -> Set<Action> {
        guard !isFilled, day <= today else { return [] }
        return day == today ? [.capture, .importMedia] : [.importMedia]
    }

    public static func validate(_ action: Action, for day: DayKey, today: DayKey, isFilled: Bool) throws(Violation) {
        if isFilled { throw .dayAlreadyFilled }
        if day > today { throw .futureDay }
        if action == .capture, day != today { throw .captureNotToday }
    }
}
