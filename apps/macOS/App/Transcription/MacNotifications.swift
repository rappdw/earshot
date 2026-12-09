import EarshotCore
import Foundation
import UserNotifications

/// The only place that touches UNUserNotificationCenter. Nothing here runs at
/// launch: the center is reached when a recording is saved or a notice is
/// posted. A notification carries fixed text, and for the silent-microphone one
/// a microphone's name. It never carries a meeting title.
final class MacNotifications: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = MacNotifications()

    override init() {
        super.init()
    }

    /// Posts only when the user allowed notifications. Errors are ignored.
    nonisolated static func post(_ notice: TranscriptReadyNotice) async {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            break
        default:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = TranscriptReadyNotice.title
        content.body = TranscriptReadyNotice.body
        let request = UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    /// The silent-microphone warning (step 24w). The same check as above; it
    /// never asks for permission, since that happens only after a recording is saved.
    nonisolated static func post(silence warning: MacRecordingWarning) async {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            break
        default:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = MacRecordingWarning.notificationTitle
        content.body = warning.notificationBody
        let request = UNNotificationRequest(identifier: "earshot-silent-microphone", content: content, trigger: nil)
        try? await center.add(request)
    }

    /// Asks for permission once: only while the answer is still undecided.
    nonisolated static func askOnce() async {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Shows the banner while earshot is in the foreground too.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
