import SwiftUI

/// RootView plus the triggers for a transcription pass: the app becoming
/// active, the route becoming ready, and the move to the background.
struct PhoneRootView: View {
    let model: AppModel
    @Environment(TranscriptionModel.self) private var transcriptions
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RootView(model: model)
            .onChange(of: scenePhase) {
                switch scenePhase {
                case .active: transcriptions.runPass()
                case .background: transcriptions.enteredBackground()
                default: break
                }
            }
            .onChange(of: model.route) {
                transcriptions.runPass()
            }
    }
}
