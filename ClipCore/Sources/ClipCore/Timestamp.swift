import Foundation

/// The date drawn on each clip of an export: an optional top line with the month and
/// year, then the day underneath.
public struct TimestampSettings: Hashable, Codable, Sendable {
    public enum Position: String, CaseIterable, Codable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight

        public var isTop: Bool { self == .topLeft || self == .topRight }
        public var isLeading: Bool { self == .topLeft || self == .bottomLeft }
    }

    /// "7 Jun" or "7th of June".
    public enum DayStyle: String, CaseIterable, Codable, Sendable {
        case short, long
    }

    public var showsYear: Bool
    public var showsMonth: Bool
    public var showsDay: Bool
    public var position: Position
    public var dayStyle: DayStyle

    public init(
        showsYear: Bool = true,
        showsMonth: Bool = true,
        showsDay: Bool = true,
        position: Position = .bottomLeft,
        dayStyle: DayStyle = .short
    ) {
        self.showsYear = showsYear
        self.showsMonth = showsMonth
        self.showsDay = showsDay
        self.position = position
        self.dayStyle = dayStyle
    }

    public var isVisible: Bool { showsYear || showsMonth || showsDay }

    /// The lines to draw for `day`: the month and year (whichever are on), then the day.
    /// The day leaves out its month when the top line already shows it, or when the
    /// export is a single month, so it reads "7th" rather than repeating "June".
    public func lines(for day: DayKey, rangeKind: ExportRange.Kind, locale: Locale = .current) -> [String] {
        let date = day.startDate(in: .gmt)
        var result: [String] = []

        let topTemplate = (showsMonth ? "MMMM" : "") + (showsYear ? "yyyy" : "")
        if !topTemplate.isEmpty {
            result.append(Self.format(date, template: topTemplate, locale: locale))
        }

        if showsDay {
            let includesMonth = !(showsMonth || rangeKind == .month)
            result.append(dayText(date, day: day.day, includesMonth: includesMonth, locale: locale))
        }
        return result
    }

    private func dayText(_ date: Date, day: Int, includesMonth: Bool, locale: Locale) -> String {
        switch dayStyle {
        case .short:
            return Self.format(date, template: includesMonth ? "dMMM" : "d", locale: locale)
        case .long:
            // Ordinals with "of" are an English way of writing dates; other languages get
            // their own long form, such as "7 juin".
            guard locale.language.languageCode == .english else {
                return Self.format(date, template: includesMonth ? "dMMMM" : "d", locale: locale)
            }
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .ordinal
            let ordinal = formatter.string(from: day as NSNumber) ?? "\(day)"
            guard includesMonth else { return ordinal }
            return "\(ordinal) of \(Self.format(date, template: "MMMM", locale: locale))"
        }
    }

    private static func format(_ date: Date, template: String, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        // Days are stored as calendar days, so format them without shifting time zone.
        formatter.timeZone = .gmt
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
