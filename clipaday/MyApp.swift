import SwiftData
import SwiftUI

@main struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        // Local only until iCloud backup in Phase 2. The model is already CloudKit-ready.
        .modelContainer(for: Entry.self)
    }
}
