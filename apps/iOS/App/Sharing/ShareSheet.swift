import SwiftUI
import UIKit

/// The system share sheet with every service Apple lets an app hide removed.
/// AirDrop stays. Save to Files has no constant and stays. App extensions
/// cannot be excluded by any app.
@MainActor
enum ShareSheet {
    static let excludedActivityTypes: [UIActivity.ActivityType] = [
        .mail,
        .message,
        .postToFacebook,
        .postToTwitter,
        .postToWeibo,
        .postToTencentWeibo,
        .postToFlickr,
        .postToVimeo,
        .sharePlay,
        .collaborationInviteWithLink,
        .collaborationCopyLink,
        .addToReadingList,
        .saveToCameraRoll,
        .openInIBooks,
        .copyToPasteboard,
        .print,
        .markupAsPDF,
        .assignToContact,
        .addToHomeScreen,
    ]

    /// `completion` runs once when the sheet finishes or is cancelled.
    static func makeController(items: [URL],
                               completion: @escaping @MainActor @Sendable () -> Void) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excludedActivityTypes
        controller.excludedActivitySectionTypes = .peopleSuggestions
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in completion() }
        }
        return controller
    }

    /// Presents on the topmost presented controller of the foreground-active
    /// scene's key window. False when there is none.
    static func present(_ controller: UIViewController) -> Bool {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
        return true
    }
}
