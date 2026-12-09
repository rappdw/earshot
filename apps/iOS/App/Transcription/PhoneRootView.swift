import SwiftUI

/// RootView plus the triggers for a transcription and library pass: the app becoming
/// active, the route becoming ready, and the move to the background.
struct PhoneRootView: View {
    let model: AppModel
    let retention: RetentionModel
    @Environment(TranscriptionModel.self) private var transcriptions
    @Environment(LibraryModel.self) private var library
    @Environment(LinkModel.self) private var links
    @Environment(PlaybackModel.self) private var playback
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RootView(model: model)
            .onChange(of: scenePhase) {
                switch scenePhase {
                case .active:
                    links.syncShareSetup()
                    transcriptions.runPass()
                    library.runPass()
                    links.runPass()
                case .background:
                    links.syncShareSetup()
                    playback.enteredBackground()
                    transcriptions.enteredBackground()
                    library.enteredBackground()
                    links.enteredBackground()
                default: break
                }
            }
            .onChange(of: scenePhase, initial: true) {
                retention.scenePhaseChanged(isActive: scenePhase == .active,
                                            isBackground: scenePhase == .background)
            }
            .onOpenURL { url in _ = model.takeSetupLink(url) }
            .onChange(of: model.route) {
                links.syncShareSetup()
                transcriptions.runPass()
                library.runPass()
                links.runPass()
            }
    }
}
