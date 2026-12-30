import FacebookCore
import UIKit
import UserNotifications

/// Where the app should go next, for requests from outside a view, such as tapping a
/// notification. The calendar acts on it once it's on screen.
@Observable final class AppRouter {
    static let shared = AppRouter()
    /// Set when a reminder is tapped; the calendar opens the camera and clears it.
    var isCameraRequested = false
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Set before launch finishes, so a tap that launched the app is still delivered.
        UNUserNotificationCenter.current().delegate = self
        startMetaSDK(application, launchOptions: launchOptions)
        return true
    }

    /// Lets Meta measure its ads for the app: from here its SDK reports installs, launches,
    /// purchases and crashes by itself. It isn't started until the App ID and Client Token
    /// from Meta's App Dashboard are in `clipaday-Info.plist`.
    private func startMetaSDK(
        _ application: UIApplication,
        launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) {
        let isConfigured = ["FacebookAppID", "FacebookClientToken"].allSatisfy { key in
            (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.isEmpty == false
        }
        guard isConfigured else { return }
        ApplicationDelegate.shared.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // The completion-handler forms, not the `async` ones: the async versions hand the
    // completion back to iOS off the main thread, which crashed the app when a reminder
    // was tapped.

    /// Tapping a reminder goes straight to the camera.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let isReminder = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            && response.notification.request.identifier.hasPrefix(NotificationService.reminderPrefix)
        nonisolated(unsafe) let completionHandler = completionHandler
        DispatchQueue.main.async {
            if isReminder { AppRouter.shared.isCameraRequested = true }
            completionHandler()
        }
    }

    /// Still show a reminder that arrives while the app is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
