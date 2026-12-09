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

    // MARK: End-of-call question (step 24t)

    /// Registers the call-end category and the delegate, and removes a call-end
    /// notification left from an earlier run. Never asks for permission.
    nonisolated static func prepareCallEnd() async {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let stop = UNNotificationAction(identifier: CallEndText.stopActionID, title: CallEndText.stopButton,
                                        options: [])
        let keep = UNNotificationAction(identifier: CallEndText.keepActionID, title: CallEndText.keepButton,
                                        options: [])
        let category = UNNotificationCategory(identifier: CallEndText.categoryID, actions: [stop, keep],
                                              intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
        withdrawCallEnd()
    }

    /// Posts the question when notifications are allowed (the same check as
    /// above). Never asks for permission. The fixed identifier makes a second
    /// question replace the first.
    nonisolated static func post(callEndQuestion questionID: String) async {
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
        content.title = CallEndText.notificationTitle
        content.body = CallEndText.notificationBody
        content.categoryIdentifier = CallEndText.categoryID
        content.userInfo = [CallEndText.questionKey: questionID]
        let request = UNNotificationRequest(identifier: CallEndText.notificationID, content: content, trigger: nil)
        try? await center.add(request)
    }

    /// Removes the call-end notification, delivered or pending.
    nonisolated static func withdrawCallEnd() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [CallEndText.notificationID])
        center.removePendingNotificationRequests(withIdentifiers: [CallEndText.notificationID])
    }

    /// Set by MacRecorderModel.live; receives (actionIdentifier, questionID).
    @MainActor static var callEndAnswerHandler: (@MainActor (String, String) -> Void)?

    @MainActor static func deliverCallEndAnswer(actionIdentifier: String, questionID: String) {
        callEndAnswerHandler?(actionIdentifier, questionID)
    }

    /// An action chosen on the call-end notification. Other notifications are
    /// left alone. Only strings cross to the main actor.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        let id = response.notification.request.content.userInfo[CallEndText.questionKey] as? String
        guard category == CallEndText.categoryID, let id else { return }
        await Self.deliverCallEndAnswer(actionIdentifier: action, questionID: id)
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
