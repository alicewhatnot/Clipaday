import ClipCore
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = FilmingPreference.horizontal.rawValue
    @AppStorage(AppSettings.reminderEnabled) private var reminderEnabled = false
    @AppStorage(AppSettings.reminderMinutes) private var reminderMinutes = AppSettings.defaultReminderMinutes
    @State private var notificationsDenied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("How you usually film", selection: $preferenceRaw) {
                        ForEach(FilmingPreference.allCases, id: \.self) { option in
                            Label(option.title, systemImage: option.systemImage).tag(option.rawValue)
                        }
                    }
                } header: {
                    Text("Filming")
                } footer: {
                    Text("Used as a default. It never changes clips you've already added.")
                }

                Section {
                    Toggle("Daily Reminder", isOn: $reminderEnabled)
                    if reminderEnabled {
                        DatePicker("Time", selection: reminderDate, displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Reminder")
                } footer: {
                    if notificationsDenied {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Notifications are turned off for this app.")
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                    openURL(url)
                                }
                            }
                            .font(.footnote)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: reminderEnabled) { _, isOn in
                Task { await updateReminder(enabling: isOn) }
            }
            .onChange(of: reminderMinutes) {
                Task { await updateReminder(enabling: reminderEnabled) }
            }
        }
    }

    /// Bridges the stored minutes to the `Date` a DatePicker needs. Only the
    /// hour and minute are used, so today's date is an arbitrary anchor.
    private var reminderDate: Binding<Date> {
        Binding {
            let time = ReminderTime(minutesSinceMidnight: reminderMinutes)
            return Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            reminderMinutes = ReminderTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0).minutesSinceMidnight
        }
    }

    private func updateReminder(enabling isOn: Bool) async {
        guard isOn else {
            NotificationService.cancelDailyReminder()
            return
        }
        guard await NotificationService.requestAuthorization() else {
            notificationsDenied = true
            reminderEnabled = false
            return
        }
        notificationsDenied = false
        try? await NotificationService.scheduleDailyReminder(at: ReminderTime(minutesSinceMidnight: reminderMinutes))
    }
}

#Preview {
    SettingsView()
}
