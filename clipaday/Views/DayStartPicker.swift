import SwiftUI

/// "Day Starts At": until when a clip taken after midnight counts as the day before.
/// In Settings, and on the Import screen, where it decides which day a late-night photo
/// is placed on.
struct DayStartPicker: View {
    @AppStorage(AppSettings.dayStartMinutes) private var minutes = 0

    var body: some View {
        Picker("Day Starts At", selection: $minutes) {
            ForEach(AppSettings.dayStartChoices, id: \.self) { choice in
                Text(Self.title(choice)).tag(choice)
            }
        }
        .sensoryFeedback(.selection, trigger: minutes)
    }

    static func title(_ minutes: Int) -> String {
        guard minutes > 0 else { return String(localized: "Midnight") }
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}
