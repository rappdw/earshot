import Testing
import EarshotCore

struct MeetingRowMenuTests {
    private func items(canEdit: Bool = true, transcript: Bool = true, audio: Bool = true, job: Bool = false,
                       inFlight: Bool = false, recording: Bool = false) -> [MeetingRowMenu.Item] {
        MeetingRowMenu.items(canEdit: canEdit, hasTranscript: transcript, hasAudio: audio,
                             hasTranscriptionJob: job, transcriptionInFlight: inFlight,
                             recordingInProgress: recording)
    }

    private func actions(_ list: [MeetingRowMenu.Item]) -> [MeetingRowAction] { list.map(\.action) }

    @Test func notEditableHasNoItems() {
        #expect(items(canEdit: false).isEmpty)
    }

    @Test func orderIsFixed() {
        #expect(actions(items()) == [.openTranscript, .playRecording, .rename, .share, .deleteRecording,
                                     .deleteMeeting])
        #expect(MeetingRowAction.allCases.map(\.rawValue) ==
                ["openTranscript", "playRecording", "rename", "share", "deleteRecording", "deleteMeeting"])
    }

    @Test func openTranscriptNeedsTranscript() {
        #expect(!actions(items(transcript: false)).contains(.openTranscript))
        #expect(actions(items()).contains(.openTranscript))
    }

    @Test func playNeedsAudioAndIsDisabledWhileRecording() {
        #expect(!actions(items(audio: false)).contains(.playRecording))
        #expect(items().first { $0.action == .playRecording }?.isEnabled == true)
        #expect(items(recording: true).first { $0.action == .playRecording }?.isEnabled == false)
    }

    @Test func deleteRecordingFollowsTheRule() {
        #expect(actions(items()).contains(.deleteRecording))
        #expect(!actions(items(transcript: false)).contains(.deleteRecording))
        #expect(!actions(items(audio: false)).contains(.deleteRecording))
        #expect(!actions(items(job: true)).contains(.deleteRecording))
        #expect(!actions(items(inFlight: true)).contains(.deleteRecording))
    }

    @Test func renameShareDeleteMeetingAlways() {
        let bare = items(transcript: false, audio: false, job: true, inFlight: true, recording: true)
        #expect(actions(bare) == [.rename, .share, .deleteMeeting])
        #expect(!bare.contains { !$0.isEnabled })
    }

    @Test func titlesImagesDestructive() {
        let expected: [(MeetingRowAction, String, String, Bool)] = [
            (.openTranscript, "Open Transcript", "doc.text", false),
            (.playRecording, "Play Recording", "play.fill", false),
            (.rename, "Rename", "pencil", false),
            (.share, "Share", "square.and.arrow.up", false),
            (.deleteRecording, "Delete Recording", "waveform.slash", true),
            (.deleteMeeting, "Delete Meeting", "trash", true),
        ]
        for (action, title, image, destructive) in expected {
            #expect(action.title == title)
            #expect(action.systemImage == image)
            #expect(action.isDestructive == destructive)
            #expect(action.id == action.rawValue)
        }
    }
}
