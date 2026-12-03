import SwiftUI

/// What the Play Recording menu item plays. `id` is the folder name.
struct PlayTarget: Identifiable, Equatable {
    let id: String
    let title: String
}

/// The player for one meeting: it starts playing when it opens and stops when
/// it closes.
struct PlayerSheet: View {
    let target: PlayTarget
    @Environment(PlaybackModel.self) private var playback
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(verbatim: target.title)
                    .font(.headline)
                PlaybackControls(model: playback)
                Spacer()
            }
            .padding()
            .navigationTitle("Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            playback.loadPhoneMeeting(folderName: target.id)
            playback.play()
        }
        .onDisappear { playback.close(key: target.id) }
        .presentationDetents([.medium])
    }
}
