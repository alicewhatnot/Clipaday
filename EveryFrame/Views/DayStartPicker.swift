import MainFrame
import SwiftUI

/// "Day Starts At": until when a clip taken after midnight counts as the day before.
/// In Settings, and on the Import screen, where it decides which day a late-night photo
/// is placed on.
struct DayStartPicker: View {
    @AppStorage(AppSettings.dayStartMinutes) private var minutes = 0
    @State private var plusAsk: [PlusFeature]?

    var body: some View {
        // Part of Plus: choosing a later start asks for it, leaving midnight in place.
        Picker(selection: Binding(
            get: { minutes },
            set: { choice in
                if choice != 0, !PlusStore.shared.isUnlocked { plusAsk = [.dayStart] } else { minutes = choice }
            }
        )) {
            ForEach(AppSettings.dayStartChoices, id: \.self) { choice in
                Text(Self.title(choice)).tag(choice)
            }
        } label: {
            PlusLabel("Day Starts At")
        }
        .sensoryFeedback(.selection, trigger: minutes)
        .plusPrompt($plusAsk)
    }

    static func title(_ minutes: Int) -> String {
        guard minutes > 0 else { return String(localized: "Midnight") }
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}
