import SwiftUI

@main
struct EarshotiOSApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
    @State private var model: AppModel
    /// Lives here, not in a screen, so a route change does not end a recording.
    @State private var recorder: RecorderModel

    init() {
        let app = AppModel(services: .live())
        let recorder = RecorderModel.live()
        TranscriptionModel.shared.connect(app: app, recorder: recorder)
        _model = State(initialValue: app)
        _recorder = State(initialValue: recorder)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRootView(model: model)
                .environment(recorder)
                .environment(TranscriptionModel.shared)
        }
    }
}
