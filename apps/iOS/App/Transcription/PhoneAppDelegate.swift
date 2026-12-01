import EarshotCore
import UIKit
import UserNotifications

/// Receives the system's calls that SwiftUI has no scene hook for: the relaunch
/// for a finished background upload, and notifications shown while earshot is open.
@MainActor
final class PhoneAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Building the model recreates the background session with its
        // identifier, so events for uploads that finished while closed arrive.
        _ = TranscriptionModel.shared
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String) async {
        AppLogger.app("transcription").info("background upload events arrived")
        await TranscriptionModel.shared.handleBackgroundEvents(identifier: identifier)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
