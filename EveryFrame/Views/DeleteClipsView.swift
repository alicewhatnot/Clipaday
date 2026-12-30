import MainFrame
import SwiftData
import SwiftUI

/// Deletes every clip between two days, or every clip there is. Reached from Settings >
/// Photos. Always confirms first, saying how many would be lost for good.
struct DeleteClipsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var entries: [Entry]
    @State private var isDeletingAll = false
    /// The last seven days, today included, until the user picks other days.
    @State private var from = DayKey.today.adding(days: -6).startDate(in: .current)
    @State private var to = DayKey.today.startDate(in: .current)
    @State private var isConfirming = false
    @State private var message: String?
    @State private var deletedCount = 0
    /// Read when the screen opens; iCloud doesn't change while it's on screen.
    private let isUsingCloud = MediaStore.isUsingCloud

    var body: some View {
        Form {
            Section {
                Toggle("All Clips", isOn: $isDeletingAll)
                if !isDeletingAll {
                    DatePicker("From", selection: $from, in: ...Date.now, displayedComponents: .date)
                        // To never comes before From: moving From past it takes To along.
                        .onChange(of: from) { _, newFrom in
                            if to < newFrom { to = newFrom }
                        }
                    DatePicker("To", selection: $to, in: min(from, .now)...Date.now, displayedComponents: .date)
                }
            } footer: {
                Text(summary)
            }
            .sensoryFeedback(.selection, trigger: isDeletingAll)

            Section {
                Button("Delete \(matching.count) Clips", role: .destructive) { isConfirming = true }
                    .disabled(matching.isEmpty)
            } footer: {
                if let message { Text(message) }
            }
        }
        .alert("Delete ^[\(matching.count) clip](inflect: true)?", isPresented: $isConfirming) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(warning)
        }
        .sensoryFeedback(.success, trigger: deletedCount)
        .onChange(of: isDeletingAll) { message = nil }
        .onChange(of: from) { message = nil }
        .onChange(of: to) { message = nil }
        .canvasFormBackground()
        .navigationTitle("Delete Clips")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Either end can be picked first; the range is put the right way round.
    private var range: ExportRange {
        ExportRange(from: DayKey(date: from, timeZone: .current), to: DayKey(date: to, timeZone: .current))
    }

    /// Every entry in the range, including a second one for a day that sync briefly
    /// duplicated, so nothing in the range is left behind.
    private var matching: [Entry] {
        guard !isDeletingAll else { return entries }
        let range = range
        return entries.filter { $0.dayKey.map(range.contains) ?? false }
    }

    private var summary: String {
        let count = matching.count
        if isDeletingAll {
            return String(localized: "Every clip in the app, whatever its date: \(count) clips.")
        }
        let dates = "\(range.start.startDate(in: .current).formatted(date: .abbreviated, time: .omitted)) – \(range.end.startDate(in: .current).formatted(date: .abbreviated, time: .omitted))"
        return String(localized: "\(dates): \(count) clips.")
    }

    private var warning: String {
        let onlyCopies = matching.filter(\.isOnlyCopy).count
        var parts: [String] = []
        if onlyCopies > 0 {
            parts.append(String(localized: "\(onlyCopies) were taken in the app and aren't in your Photos library, so they'll be gone for good. Save them to Photos first to keep them."))
        }
        parts.append(String(localized: "Clips from your Photos library stay there."))
        if isUsingCloud {
            parts.append(String(localized: "They're also removed from your other devices."))
        }
        parts.append(String(localized: "This can't be undone."))
        return parts.joined(separator: " ")
    }

    private func delete() {
        let toDelete = matching
        do {
            try EntryStore(context: modelContext).delete(toDelete)
            deletedCount += toDelete.count
            message = String(localized: "Deleted \(toDelete.count) clips.")
        } catch {
            message = error.localizedDescription
        }
    }
}
