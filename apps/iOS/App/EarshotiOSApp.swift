import SwiftUI

@main
struct EarshotiOSApp: App {
    @State private var model = AppModel(services: .live())
    /// Lives here, not in a screen, so a route change does not end a recording.
    @State private var recorder = RecorderModel.live()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .environment(recorder)
        }
    }
}
