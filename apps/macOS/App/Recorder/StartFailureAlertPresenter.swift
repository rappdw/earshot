import AppKit
import EarshotCore

/// Shows a failed start as an app-modal alert (step 24aa). One at a time.
@MainActor
enum StartFailureAlertPresenter {
    private static var isShowing = false

    static func show(_ failure: MacStartFailureAlert) {
        guard !isShowing else { return }
        isShowing = true
        // runModal() runs a nested run loop and does not return until the alert
        // is answered. A main-actor Task body is a block on the serial main
        // dispatch queue, so it would stall every other main-actor job for that
        // time. A block the run loop itself performs is not a main-queue block,
        // so the main queue keeps draining while the alert is up.
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated {
                NSApp.activate()
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = failure.title
                alert.informativeText = failure.message
                _ = alert.runModal()
                isShowing = false
            }
        }
    }
}
