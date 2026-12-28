/// The daily reminder time, stored as minutes after midnight.
public struct ReminderTime: Hashable, Codable, Sendable {
    public static let defaultTime = ReminderTime(hour: 20, minute: 0)

    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) {
        self.init(minutesSinceMidnight: hour * 60 + minute)
    }

    /// Wraps out-of-range values onto the 24-hour clock rather than failing.
    public init(minutesSinceMidnight: Int) {
        let wrapped = ((minutesSinceMidnight % 1440) + 1440) % 1440
        hour = wrapped / 60
        minute = wrapped % 60
    }

    public var minutesSinceMidnight: Int { hour * 60 + minute }
}
