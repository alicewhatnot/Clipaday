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
    @Environment(\.modelContext) private var modelContext
    @Query private var entries: [Entry]
    @AppStorage(AppSettings.theme) private var themeID = AppTheme.standard.id

    var body: some View {
        Group {
            if FilmingPreference(rawValue: preferenceRaw) == nil {
                OnboardingView()
            } else {
                CalendarView()
            }
        }
        .environment(\.appTheme, AppTheme.named(themeID))
        .tint(AppTheme.named(themeID).accentColor)
        // UIKit parts (alerts, the photo picker) take their tint from the window.
        .onChange(of: themeID, initial: true) { _, id in
            let tint = AppTheme.named(id).uiAccent
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.windows.forEach { $0.tintColor = tint }
            }
        }
        .task {
            // Finds iCloud and moves any local media into it, before anything is shown
            // from another device.
            await MediaStore.prepareCloud()
            // Export settings from the user's other devices, and theirs from here.
            #if DEBUG
            // `-noSettingsSync YES` keeps settings set for screenshots from being
            // replaced by the simulator's copy in iCloud.
            if !UserDefaults.standard.bool(forKey: "noSettingsSync") { SettingsSync.shared.start() }
            #else
            SettingsSync.shared.start()
            #endif
            PlusStore.shared.start()
            // Removes cached renders and copies not used for a month.
            await ExportCache.trim()
        }
        // Checks which clips have sound, as they're added or arrive.
        .task(id: entries.filter { $0.hasAudio == nil }.count) {
            await AudioScanner.scan(entries, in: modelContext)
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
