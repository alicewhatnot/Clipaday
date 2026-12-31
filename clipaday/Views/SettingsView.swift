import ClipCore
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(AppSettings.filmingPreference) private var preferenceRaw = FilmingPreference.horizontal.rawValue
    @AppStorage(AppSettings.dayStartMinutes) private var dayStartMinutes = 0
    @AppStorage(AppSettings.showButtonLabels) private var showButtonLabels = true
    @AppStorage(AppSettings.reminderEnabled) private var reminderEnabled = false
    @State private var plusAsk: [PlusFeature]?
    #if DEBUG
    @State private var isShowingPlusDebug = false
    #endif
    @AppStorage(AppSettings.reminderMinutes) private var reminderMinutes = AppSettings.defaultReminderMinutes
    @State private var notificationsDenied = false
    @Query private var entries: [Entry]
    @State private var isConfirmingSaveAll = false
    @State private var saveAllProgress: (done: Int, total: Int)?
    @State private var saveAllMessage: String?
    @AppStorage(AppSettings.theme) private var themeID = AppTheme.standard.id
    /// Read when Settings opens; iCloud doesn't change while it's on screen.
    private let isUsingCloud = MediaStore.isUsingCloud

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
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
                    Text("Only changes suggested orientation.")
                }

                Section {
                    DayStartPicker()
                } header: {
                    Text("Days")
                } footer: {
                    Text(dayStartMinutes == 0
                        ? "Each day runs from midnight to midnight."
                        : "Clips taken after midnight but before \(dayStartTitle(dayStartMinutes)) count as the day before. This doesn't move any clips already saved.")
                }

                Section {
                    Toggle("Show Button Labels", isOn: $showButtonLabels)
                } header: {
                    Text("Display")
                } footer: {
                    Text("Shows the words Import and Export next to their icons on the homepage.")
                }

                Section {
                    // Part of Plus: turning it on asks for it. Turning it off always works.
                    Toggle(isOn: Binding(
                        get: { reminderEnabled },
                        set: { isOn in
                            if isOn, !PlusStore.shared.isUnlocked { plusAsk = [.dailyReminder] } else { reminderEnabled = isOn }
                        }
                    )) {
                        PlusLabel("Daily Reminder")
                    }
                    .plusPrompt($plusAsk)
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

                Section {
                    LabeledContent("iCloud") {
                        Text(isUsingCloud ? "On" : "Off")
                    }
                } header: {
                    Text("Backup")
                } footer: {
                    if isUsingCloud {
                        Text("Your clips are backed up to iCloud and kept in sync on Apple devices in the same Apple Account.")
                    } else {
                        // Clips taken in the app live only in its container without iCloud,
                        // so deleting the app deletes them: say so plainly.
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Deleting the app deletes clips taken in it", systemImage: "exclamationmark.triangle")
                                .font(.footnote.weight(.semibold))
                            Text("Your clips are only on this device. To keep them, turn on iCloud Drive in the Settings app, or use Save All to Photos.")
                        }
                    }
                }

                Section {
                    if let progress = saveAllProgress {
                        ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                            Text("Saving \(progress.done) of \(progress.total)…")
                        }
                    } else {
                        Button("Save All to Photos") { isConfirmingSaveAll = true }
                            .disabled(unsavedEntries.isEmpty)
                    }
                    NavigationLink("Delete Clips") { DeleteClipsView() }
                } header: {
                    Text("Photos")
                } footer: {
                    if let saveAllMessage {
                        Text(saveAllMessage)
                    } else if unsavedEntries.isEmpty {
                        Text("Every clip taken in the app is in your Photos library.")
                    } else {
                        Text(isUsingCloud
                            ? (unsavedEntries.count == 1
                               ? "1 clip taken in the app isn't in your Photos library yet. It's backed up to iCloud."
                               : "\(unsavedEntries.count) clips taken in the app aren't in your Photos library yet. They're backed up to iCloud.")
                            : (unsavedEntries.count == 1
                               ? "1 clip taken in the app isn't in your Photos library yet. Deleting the app would delete it."
                               : "\(unsavedEntries.count) clips taken in the app aren't in your Photos library yet. Deleting the app would delete them."))
                    }
                }

                PlusSettingsSection()

                CacheSettingsSection()
                    .id("storage")

                Section {
                    ThemePicker(selection: $themeID)
                } header: {
                    Text("Theme")
                }

                Section {
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
            }
            .alert(
                "Save \(unsavedEntries.count) clips to Photos?",
                isPresented: $isConfirmingSaveAll
            ) {
                Button("Save to Photos") { Task { await saveAll() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The app keeps its own copies too.")
            }
            #if DEBUG
            .sheet(isPresented: $isShowingPlusDebug) { NavigationStack { PlusView(showsDone: true) } }
            .task {
                // `-openPlus YES` opens the Plus page, for testing.
                if UserDefaults.standard.bool(forKey: "openPlus") { isShowingPlusDebug = true }
                // `-settingsAtBottom YES` scrolls to Storage, for testing.
                guard UserDefaults.standard.bool(forKey: "settingsAtBottom") else { return }
                try? await Task.sleep(for: .milliseconds(300))
                reader.scrollTo("storage", anchor: .top)
            }
            #endif
            }
            .canvasFormBackground()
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

    private func dayStartTitle(_ minutes: Int) -> String { DayStartPicker.title(minutes) }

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

    /// Taken in the app and never saved. Imported clips are already in the library.
    private var unsavedEntries: [Entry] {
        entries.filter(\.isOnlyCopy).sorted { $0.day < $1.day }
    }

    private func saveAll() async {
        let toSave = unsavedEntries
        saveAllMessage = nil
        saveAllProgress = (0, toSave.count)
        var failures = 0
        for (index, entry) in toSave.enumerated() {
            do {
                let mediaURL = try MediaStore.url(for: entry.mediaPath)
                let pairedURL = try entry.pairedVideoPath.map(MediaStore.url(for:))
                await MediaStore.download([mediaURL, pairedURL].compactMap { $0 })
                try await PhotoLibraryService.save(kind: entry.kind, mediaURL: mediaURL, pairedVideoURL: pairedURL)
                entry.exportedAt = .now
            } catch PhotoLibraryService.SaveError.accessDenied {
                saveAllMessage = PhotoLibraryService.SaveError.accessDenied.localizedDescription
                saveAllProgress = nil
                return
            } catch {
                failures += 1
            }
            saveAllProgress = (index + 1, toSave.count)
        }
        saveAllProgress = nil
        saveAllMessage = failures == 0
            ? String(localized: "Saved \(toSave.count) clips to Photos.")
            : String(localized: "Saved \(toSave.count - failures) clips. \(failures) couldn't be saved.")
    }

    private func updateReminder(enabling isOn: Bool) async {
        guard isOn else {
            await NotificationService.cancelReminders()
            return
        }
        guard await NotificationService.requestAuthorization() else {
            notificationsDenied = true
            reminderEnabled = false
            return
        }
        notificationsDenied = false
        // Scheduled here too, as permission may only just have been given.
        await NotificationService.scheduleReminders(
            at: ReminderTime(minutesSinceMidnight: reminderMinutes),
            dayStartsAt: AppSettings.dayStart,
            filledDays: Set(entries.compactMap(\.dayKey))
        )
    }
}

/// The themes as a row of swatches, each the theme's main colour, with the chosen
/// theme's name above.
private struct ThemePicker: View {
    @Binding var selection: String

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppTheme.named(selection).name)
                .font(.headline)
                .contentTransition(.opacity)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(AppTheme.all) { theme in
                    let isSelected = theme.id == selection
                    Button {
                        withAnimation(.snappy) { selection = theme.id }
                    } label: {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(theme.swatch)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), lineWidth: 2)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

#Preview {
    SettingsView()
}
