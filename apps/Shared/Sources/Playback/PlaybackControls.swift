import EarshotCore
import SwiftUI

/// The player: a scrub bar, the times, back 15, play or pause, forward 15.
/// A meeting with no audio shows "Audio removed" instead.
struct PlaybackControls: View {
    let model: PlaybackModel
    @State private var isDragging = false
    @State private var dragValue = 0.0

    var body: some View {
        switch model.availability {
        case .none, .loading:
            EmptyView()
        case .noAudio:
            Text(verbatim: MeetingListRow.audioRemovedText)
                .foregroundStyle(.secondary)
        case .unplayable:
            Text("This recording could not be played.")
                .foregroundStyle(.secondary)
        case .ready:
            player
        }
    }

    private var player: some View {
        VStack(spacing: 8) {
            Slider(value: scrubValue, in: 0...max(model.duration, 0.1), onEditingChanged: { editing in
                if editing {
                    dragValue = model.position
                    isDragging = true
                } else {
                    model.seek(to: dragValue)
                    isDragging = false
                }
            })
            .accessibilityLabel("Position")
            HStack {
                Text(verbatim: isDragging ? RecordingTimeText.elapsed(dragValue) : model.elapsedText)
                Spacer()
                Text(verbatim: model.totalText)
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack(spacing: 28) {
                Button {
                    model.skip(by: -MeetingPlayback.skipInterval)
                } label: {
                    Label("Back 15 seconds", systemImage: "gobackward.15")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                }
                .buttonStyle(.borderless)
                Button {
                    model.togglePlay()
                } label: {
                    Label(model.isPlaying ? "Pause" : "Play",
                          systemImage: model.isPlaying ? "pause.fill" : "play.fill")
                        .labelStyle(.iconOnly)
                        .font(.title)
                }
                .buttonStyle(.borderless)
                .disabled(!model.canPlay && !model.isPlaying)
                Button {
                    model.skip(by: MeetingPlayback.skipInterval)
                } label: {
                    Label("Forward 15 seconds", systemImage: "goforward.15")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                }
                .buttonStyle(.borderless)
            }
            if let text = model.refusalText {
                Text(verbatim: text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var scrubValue: Binding<Double> {
        Binding(get: { isDragging ? dragValue : model.position }, set: { dragValue = $0 })
    }
}
