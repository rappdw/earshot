import AppKit
import Foundation

/// Owns the app's models, so the menu-bar item and the windows share them, and
/// keeps a recording safe at quit.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    let app: AppModel
    let recorder: MacRecorderModel
    let transcription: MacTranscriptionModel

    override init() {
        let app = AppModel(services: .live())
        self.app = app
        let recorder = MacRecorderModel.live(app: app)
        self.recorder = recorder
        let transcription = MacTranscriptionModel.live(app: app)
        transcription.connect(recorder: recorder)
        self.transcription = transcription
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = self.app
        let recorder = self.recorder
        // Its first pass runs when the recorder's launch ends with a delivery pass.
        transcription.start()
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
