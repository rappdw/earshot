import AppKit
import Foundation

/// Owns the app's models, so the menu-bar item and the windows share them, and
/// keeps a recording safe at quit.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    let app: AppModel
    let recorder: MacRecorderModel

    override init() {
        let app = AppModel(services: .live())
        self.app = app
        self.recorder = MacRecorderModel.live(app: app)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = self.app
        let recorder = self.recorder
        Task {
            await app.launch()
            await recorder.launch()
        }
    }

    /// Closing the library window must not quit the app in the middle of a recording.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// An idle app quits at once. Otherwise the running recording is stopped,
    /// finished and delivered first, then the app quits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if recorder.isIdle { return .terminateNow }
        let recorder = self.recorder
        Task {
            await recorder.prepareForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
