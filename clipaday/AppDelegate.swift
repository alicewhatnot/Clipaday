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
        return true
    }

    /// Tapping a reminder goes straight to the camera.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.identifier.hasPrefix(NotificationService.reminderPrefix)
        else { return }
        await MainActor.run { AppRouter.shared.isCameraRequested = true }
    }

    /// Still show a reminder that arrives while the app is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
