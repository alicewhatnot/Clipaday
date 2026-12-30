import MainFrame
import Foundation
import StoreKit
import SwiftUI

/// Counts finished exports and asks for a rating through the system prompt when
/// `ReviewPolicy` says it's time. Apple's own prompt only: the App Store doesn't allow a
/// custom "Enjoying it?" screen in front of it.
@MainActor
enum ReviewPrompt {
    static func exportFinished() {
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: AppSettings.finishedExports) + 1, forKey: AppSettings.finishedExports)
    }

    /// Asks, if it's time, and remembers this version was asked.
    static func askIfDue(clipCount: Int, using requestReview: RequestReviewAction) {
        let defaults = UserDefaults.standard
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard ReviewPolicy.shouldAsk(
            clipCount: clipCount,
            finishedExports: defaults.integer(forKey: AppSettings.finishedExports),
            lastAskedVersion: defaults.string(forKey: AppSettings.reviewAskedVersion),
            currentVersion: version
        ) else { return }
        defaults.set(version, forKey: AppSettings.reviewAskedVersion)
        requestReview()
    }
}
