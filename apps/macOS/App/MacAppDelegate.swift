import AppKit
import EarshotCore
import Foundation

/// Owns the app's models, so the menu-bar item and the windows share them, and
/// keeps a recording safe at quit.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    let app: AppModel
    let recorder: MacRecorderModel
    let transcription: MacTranscriptionModel
    let library: MacLibraryModel
    let pending: MacPendingModel
    let importer: MacBundleImportModel
    /// Plays a meeting's audio; stops when a recording starts.
    let playback: PlaybackModel

    override init() {
        let app = AppModel(services: .live())
        self.app = app
        let recorder = MacRecorderModel.live(app: app)
        self.recorder = recorder
        let transcription = MacTranscriptionModel.live(app: app)
        transcription.connect(recorder: recorder)
        self.transcription = transcription
        // After the transcription model, so its delivery hook runs first and the library's after it.
        let library = MacLibraryModel.live(app: app, transcription: transcription)
        library.connect(recorder: recorder)
        self.library = library
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let pending = MacPendingModel(library: library, transcription: transcription, support: support,
                                      timeZone: .current)
        pending.connect()
        self.pending = pending
        let importer = MacBundleImportModel(library: library, transcription: transcription, app: app)
        self.importer = importer
        library.isImporting = { [weak importer] in importer?.isWorking ?? false }
        library.isDelivering = { [weak recorder] in recorder?.isDelivering ?? false }
        app.onContextFoldersChanged = { [weak recorder, weak library] in
            library?.contextFoldersChanged()
            Task { await recorder?.deliverPass() }
        }
        app.moveEarlierMeetings = { [weak library] context, progress in
            await library?.moveEarlierMeetings(of: context, progress: progress)
                ?? MacMeetingMoveError.notFound.message
        }
        let playback = PlaybackModel(recordingInProgress: { [weak recorder] in
            recorder.map { $0.activity != .idle } ?? false
        })
        recorder.onWillStartRecording = { [weak playback] in playback?.recordingWillStart() }
        self.playback = playback
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = self.app
        let recorder = self.recorder
        // Its first pass runs when the recorder's launch ends with a delivery pass.
        transcription.start()
        library.start()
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
