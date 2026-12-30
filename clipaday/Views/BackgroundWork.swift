import SwiftUI
import UIKit

/// Long imports and exports: extra time from iOS if the user leaves the app, and the
/// line that tells them they can.
enum BackgroundWork {
    /// Asks iOS for extra time if the user leaves the app mid-task. When that runs out iOS
    /// suspends the app, and the work carries on once it's opened again. Call the returned
    /// closure when the work ends.
    static func begin(_ name: String) -> () -> Void {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: name) {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        return {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
    }
}

/// Shown under the progress of an import or export.
struct BackgroundWorkHint: View {
    var body: some View {
        if #available(iOS 26, *) {
            Text("You can switch to another app while this runs: it carries on in the background. If it's stopped, it picks up where it left off.")
        } else {
            Text("You can switch to another app while this runs, but don't close Clip a Day. If you're away for long, iOS pauses it until you come back.")
        }
    }
}
