import Foundation

/// What the Mac shows for a start that failed (step 24aa).
public struct MacStartFailureAlert: Sendable, Equatable {
    public let title: String
    public let message: String

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }
}

/// Step 24aa: when the menu window closes on Record, and what a failed start shows.
public enum MacRecordStart {
    /// The title of the alert a failed start shows.
    public static let failureTitle = "Recording did not start"

    /// A Record click, or Return in the form, begins a start and closes the
    /// menu window exactly when Record can start and no start is running.
    public static func closesMenuWindow(canStart: Bool, startInProgress: Bool) -> Bool {
        canStart && !startInProgress
    }

    /// Every failure is shown. The message is the failure's own text, the one
    /// the menu window shows in red.
    public static func failureAlert(for error: MacRecordingStartError) -> MacStartFailureAlert {
        MacStartFailureAlert(title: failureTitle, message: error.message)
    }
}
