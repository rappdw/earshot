import Testing
import EarshotCore

struct MacRecordStartTests {
    @Test func closesWhenRecordCanStart() {
        #expect(MacRecordStart.closesMenuWindow(canStart: true, startInProgress: false))
    }

    @Test func staysOpenWhenRecordCannotStart() {
        #expect(!MacRecordStart.closesMenuWindow(canStart: false, startInProgress: false))
        #expect(!MacRecordStart.closesMenuWindow(canStart: false, startInProgress: true))
    }

    @Test func staysOpenWhileAStartRuns() {
        #expect(!MacRecordStart.closesMenuWindow(canStart: true, startInProgress: true))
    }

    @Test func failureTitle() {
        #expect(MacRecordStart.failureTitle == "Recording did not start")
    }

    @Test func everyFailureHasAnAlertWithItsOwnMessage() {
        let errors: [MacRecordingStartError] = [
            .alreadyRecording, .microphoneDenied, .noMicrophone,
            .microphoneNotConnected(name: "USB Camera"), .systemAudioDenied,
            .couldNotStartCapture(status: -50), .couldNotCreateFolder,
            .contextFolderUnavailable(.business),
        ]
        for error in errors {
            let alert = MacRecordStart.failureAlert(for: error)
            #expect(alert.title == MacRecordStart.failureTitle)
            #expect(alert.message == error.message)
        }
        #expect(MacRecordStart.failureAlert(for: .microphoneDenied).message
            == "SoundMargin is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone.")
    }
}
