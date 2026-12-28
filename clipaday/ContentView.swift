import ClipCore
import SwiftData
import SwiftUI

/// Onboarding until a filming preference is chosen, then the calendar.
struct ContentView: View {
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = ""
    @AppStorage(AppSettings.reminderEnabled) private var reminderEnabled = false
    @AppStorage(AppSettings.reminderMinutes) private var reminderMinutes = AppSettings.defaultReminderMinutes
    @AppStorage(AppSettings.dayStartMinutes) private var dayStartMinutes = 0
    @Environment(\.scenePhase) private var scenePhase
    @Query private var entries: [Entry]

    var body: some View {
        Group {
            if FilmingPreference(rawValue: preferenceRaw) == nil {
                OnboardingView()
            } else {
                CalendarView()
            }
        }
        .task {
            // Finds iCloud and moves any local media into it, before anything is shown
            // from another device.
            await MediaStore.prepareCloud()
        }
        // Keeps the batch of reminders current: re-run whenever a clip is added or removed
        // (here or by sync), the reminder or day start changes, or the app comes to the
        // front, which also tops the batch back up as days pass.
        .task(id: ReminderInputs(
            isEnabled: reminderEnabled && scenePhase == .active,
            minutes: reminderMinutes,
            dayStart: dayStartMinutes,
            filledDays: Set(entries.compactMap(\.dayKey))
        )) {
            guard scenePhase == .active else { return }
            if reminderEnabled {
                await NotificationService.scheduleReminders(
                    at: ReminderTime(minutesSinceMidnight: reminderMinutes),
                    dayStartsAt: dayStartMinutes,
                    filledDays: Set(entries.compactMap(\.dayKey))
                )
            } else {
                await NotificationService.cancelReminders()
            }
        }
    }
}

private struct ReminderInputs: Equatable {
    let isEnabled: Bool
    let minutes: Int
    let dayStart: Int
    let filledDays: Set<DayKey>
}

#Preview {
    ContentView()
        .modelContainer(for: Entry.self, inMemory: true)
}
