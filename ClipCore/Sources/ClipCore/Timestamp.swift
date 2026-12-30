import Foundation

/// The date drawn on each clip of an export: the year on top (if wanted), then the day,
/// with its month if wanted, underneath.
public struct TimestampSettings: Hashable, Codable, Sendable {
    public enum Position: String, CaseIterable, Codable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight

        public var isTop: Bool { self == .topLeft || self == .topRight }
        public var isLeading: Bool { self == .topLeft || self == .bottomLeft }
    }

    /// "22 Dec" or "22nd December"; without the month, "22" or "22nd".
    public enum DateStyle: String, CaseIterable, Codable, Sendable {
        case short, long
    }

    public var isShown: Bool
    /// Only takes effect with the month on: a year over a bare day number reads oddly.
    public var showsYear: Bool
    public var showsMonth: Bool
    public var position: Position
    public var style: DateStyle
    public var font: TextFont

    public init(
        isShown: Bool = true,
        showsYear: Bool = true,
        showsMonth: Bool = true,
        position: Position = .bottomLeft,
        style: DateStyle = .short,
        font: TextFont = .system
    ) {
        self.isShown = isShown
        self.showsYear = showsYear
        self.showsMonth = showsMonth
        self.position = position
        self.style = style
        self.font = font
    }

    /// Whether the year line is drawn, which needs the month too.
    public var includesYear: Bool { showsYear && showsMonth }

    /// The top line: the year, or nil when it's off.
    public func yearLine(for day: DayKey, locale: Locale = .current) -> String? {
        guard isShown, includesYear else { return nil }
        return Self.format(day.startDate(in: .gmt), template: "yyyy", locale: locale)
    }

    /// The bottom line: the day, with its month when that's on.
    public func dateLine(for day: DayKey, locale: Locale = .current) -> String? {
        guard isShown else { return nil }
        let date = day.startDate(in: .gmt)
        switch style {
        case .short:
            return Self.format(date, template: showsMonth ? "dMMM" : "d", locale: locale)
        case .long:
            // Ordinals are an English way of writing dates; other languages get their own
            // long form, such as "22 décembre".
            guard locale.language.languageCode == .english else {
                return Self.format(date, template: showsMonth ? "dMMMM" : "d", locale: locale)
            }
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .ordinal
            let ordinal = formatter.string(from: day.day as NSNumber) ?? "\(day.day)"
            guard showsMonth else { return ordinal }
            return "\(ordinal) \(Self.format(date, template: "MMMM", locale: locale))"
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
