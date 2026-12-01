import SwiftUI

/// The token screen replaces the home screen, which holds the Stop button. A
/// recording that is running when the token is refused keeps recording, so
/// this row lets the person stop it from the token screen.
struct RecordingBanner: View {
    @Environment(RecorderModel.self) private var recorder

    var body: some View {
        if recorder.canStop {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "A recording is running (" + recorder.elapsedText
                     + "). It keeps recording until you stop it.")
                Button(role: .destructive) {
                    Task { await recorder.stopTapped() }
                } label: {
                    Label("Stop Recording", systemImage: "stop.circle")
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial)
        }
    }
}
