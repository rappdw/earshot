import SwiftUI

@main
struct EarshotiOSApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
    @State private var model: AppModel
    /// Lives here, not in a screen, so a route change does not end a recording.
    @State private var recorder: RecorderModel
    /// The summaries, search, rename and delete of the meetings list.
    @State private var library: LibraryModel
    /// Links being sent to earmark and followed until they are meetings.
    @State private var links: LinkModel
    /// Share preparation, and the removal of a share's files.
    @State private var share: ShareModel
    /// Plays a meeting's audio; stops when a recording starts or the app leaves the foreground.
    @State private var playback: PlaybackModel
    /// Deletes expired audio when the app is active.
    private let retention: RetentionModel

    init() {
        let app = AppModel(services: .live())
        let recorder = RecorderModel.live()
        TranscriptionModel.shared.connect(app: app, recorder: recorder)
        app.onSettingsSheetClosed = { [weak recorder] in recorder?.refreshContext() }
        let retention = RetentionModel.live(recorder: recorder)
        let library = LibraryModel.live(transcriptions: TranscriptionModel.shared, retention: retention.retention)
        library.connect(app: app, recorder: recorder)
        let links = LinkModel.live(transcriptions: TranscriptionModel.shared)
        links.connect(app: app, recorder: recorder)
        let playback = PlaybackModel.live(recorder: recorder)
        recorder.onWillStartRecording = { [weak playback] in playback?.recordingWillStart() }
        let share = ShareModel.live(retention: retention.retention)
        Task { await share.sweepLeftovers() }
        self.retention = retention
        _playback = State(initialValue: playback)
        _share = State(initialValue: share)
        _model = State(initialValue: app)
        _recorder = State(initialValue: recorder)
        _library = State(initialValue: library)
        _links = State(initialValue: links)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRootView(model: model, retention: retention)
                .environment(recorder)
                .environment(TranscriptionModel.shared)
                .environment(library)
                .environment(links)
                .environment(share)
                .environment(playback)
        }
    }
}
