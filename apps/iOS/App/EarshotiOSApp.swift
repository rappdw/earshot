import SwiftUI

@main
struct EarshotiOSApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
    @State private var model: AppModel
    /// Lives here, not in a screen, so a route change does not end a recording.
    @State private var recorder: RecorderModel
    /// The summaries, search, rename and delete of the meetings list.
    @State private var library: LibraryModel
    /// Share preparation, and the removal of a share's files.
    @State private var share: ShareModel
    /// Deletes expired audio when the app is active.
    private let retention: RetentionModel

    init() {
        let app = AppModel(services: .live())
        let recorder = RecorderModel.live()
        TranscriptionModel.shared.connect(app: app, recorder: recorder)
        let library = LibraryModel.live(transcriptions: TranscriptionModel.shared)
        library.connect(app: app, recorder: recorder)
        let retention = RetentionModel.live(recorder: recorder)
        let share = ShareModel.live(retention: retention.retention)
        Task { await share.sweepLeftovers() }
        self.retention = retention
        _share = State(initialValue: share)
        _model = State(initialValue: app)
        _recorder = State(initialValue: recorder)
        _library = State(initialValue: library)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRootView(model: model, retention: retention)
                .environment(recorder)
                .environment(TranscriptionModel.shared)
                .environment(library)
                .environment(share)
        }
    }
}
