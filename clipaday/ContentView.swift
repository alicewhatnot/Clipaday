import ClipCore
import SwiftData
import SwiftUI

/// Onboarding until a filming preference is chosen, then the calendar.
struct ContentView: View {
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = ""
    @AppStorage(AppSettings.reminderEnabled) private var reminderEnabled = false
    @AppStorage(AppSettings.reminderMinutes) private var reminderMinutes = AppSettings.defaultReminderMinutes

    var body: some View {
        Group {
            if FilmingPreference(rawValue: preferenceRaw) == nil {
                OnboardingView()
            } else {
                CalendarView()
            }
        }
        .task {
            // Re-registers the reminder in case it was lost, for example after
            // notifications were turned off and on again in Settings.
            if reminderEnabled, await NotificationService.requestAuthorization() {
                try? await NotificationService.scheduleDailyReminder(at: ReminderTime(minutesSinceMidnight: reminderMinutes))
            }
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Entry.self, inMemory: true)
}
