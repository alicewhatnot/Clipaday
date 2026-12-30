import os
import SwiftData
import SwiftUI

@main struct MyApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate

    /// Entries sync through the user's private CloudKit database; their media files sync
    /// separately through iCloud Drive (see `MediaStore`). Without an iCloud account the
    /// same store simply stays on the device.
    private let container: ModelContainer = {
        let cloud = ModelConfiguration(cloudKitDatabase: .private(MediaStore.iCloudContainer))
        do {
            return try ModelContainer(for: Entry.self, configurations: cloud)
        } catch {
            // Never leave the app unable to open: fall back to the same store, unsynced.
            Logger(subsystem: "everyframe", category: "sync")
                .error("CloudKit store failed, using local only: \(error.localizedDescription, privacy: .public)")
            do {
                return try ModelContainer(for: Entry.self, configurations: ModelConfiguration(cloudKitDatabase: .none))
            } catch {
                fatalError("Couldn't open the clip database: \(error)")
            }
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(container)
    }
}
