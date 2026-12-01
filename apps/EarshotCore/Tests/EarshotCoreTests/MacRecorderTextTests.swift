import Foundation
import Testing
import EarshotCore

struct MacRecorderTextTests {
    // MARK: Menu-bar item

    @Test func idleAppearanceIsWaveformWithoutText() {
        let a = MenuBarAppearance.of(.idle)
        #expect(a.symbolName == "waveform")
        #expect(a.text == nil)
        #expect(a.accessibilityLabel == "earshot")
        #expect(!a.isRecording)
    }

    @Test func recordingAppearanceShowsElapsed() {
        let a = MenuBarAppearance.of(.recording(elapsedSeconds: 61))
        #expect(a.symbolName == "record.circle.fill")
        #expect(a.text == "1:01")
        #expect(a.accessibilityLabel == "earshot, recording, 1:01")
        #expect(a.isRecording)
        #expect(MenuBarAppearance.of(.recording(elapsedSeconds: 3_725)).text == "1:02:05")
    }

    @Test func startingAndSavingAppearances() {
        let starting = MenuBarAppearance.of(.starting)
        #expect(starting == MenuBarAppearance(symbolName: "record.circle", text: "Starting",
                                              accessibilityLabel: "earshot, starting a recording", isRecording: true))
        let saving = MenuBarAppearance.of(.saving)
        #expect(saving == MenuBarAppearance(symbolName: "waveform", text: "Saving",
                                            accessibilityLabel: "earshot, saving a recording", isRecording: false))
    }

    @Test func recordingDiffersFromIdle() {
        let idle = MenuBarAppearance.of(.idle)
        let recording = MenuBarAppearance.of(.recording(elapsedSeconds: 0))
        #expect(recording.symbolName != idle.symbolName)
        #expect(recording.text != idle.text)
        #expect(recording.isRecording != idle.isRecording)
        #expect(recording.accessibilityLabel != idle.accessibilityLabel)
        let starting = MenuBarAppearance.of(.starting)
        #expect(starting != idle)
        #expect(starting.symbolName != idle.symbolName)
        #expect(starting.isRecording)
    }

    // MARK: Form

    @Test func formStartsFromSettingsContext() {
        let cases: [(MeetingContext?, RecordingDestination)] = [
            (.business, .context(.business)), (.personal, .context(.personal)), (nil, .meetingsFolder)]
        for (context, destination) in cases {
            let form = RecorderForm.initial(settings: EarshotSettings(defaultContext: context))
            #expect(form.destination == destination)
            #expect(form.title == "")
            #expect(form.mode == .call)
            #expect(!form.destinationEdited)
        }
    }

    @Test func untouchedFormFollowsSettings() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        form.refresh(settings: EarshotSettings(defaultContext: .personal))
        #expect(form.destination == .context(.personal))
        form.refresh(settings: EarshotSettings(defaultContext: nil))
        #expect(form.destination == .meetingsFolder)
        #expect(!form.destinationEdited)
    }

    @Test func chosenContextIsKept() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        form.choose(.meetingsFolder)
        #expect(form.destinationEdited)
        form.refresh(settings: EarshotSettings(defaultContext: .personal))
        #expect(form.destination == .meetingsFolder)
    }

    @Test func resetClearsTitleAndChoice() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        form.title = "Weekly sync"
        form.mode = .inPerson
        form.choose(.context(.personal))
        form.reset(settings: EarshotSettings(defaultContext: .business))
        #expect(form.title == "")
        #expect(form.destination == .context(.business))
        #expect(!form.destinationEdited)
        #expect(form.mode == .inPerson)
        form.refresh(settings: EarshotSettings(defaultContext: .personal))
        #expect(form.destination == .context(.personal))
    }

    // MARK: Texts

    @Test func startErrorTextsAreExact() {
        #expect(MacRecordingStartError.alreadyRecording.message == "A recording is already running.")
        #expect(MacRecordingStartError.microphoneDenied.message
                == "earshot is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone.")
        #expect(MacRecordingStartError.noMicrophone.message
                == "There is no microphone to record from. Connect one, or choose one in earshot's Settings.")
        #expect(MacRecordingStartError.microphoneNotConnected(name: "USB Camera").message
                == "The microphone \"USB Camera\" is not connected. Connect it, or choose another one in earshot's Settings. Nothing was recorded.")
        #expect(MacRecordingStartError.systemAudioDenied.message
                == "earshot is not allowed to record system audio. Allow it in System Settings, Privacy and Security, Screen and System Audio Recording, then try again.")
        #expect(MacRecordingStartError.couldNotStartCapture(status: 560947818).message
                == "earshot could not start recording (status 560947818).")
        #expect(MacRecordingStartError.couldNotCreateFolder.message == "earshot could not create the recording folder.")
        let all: [MacRecordingStartError] = [
            .alreadyRecording, .microphoneDenied, .noMicrophone, .microphoneNotConnected(name: "A"),
            .systemAudioDenied, .couldNotStartCapture(status: 1), .couldNotCreateFolder]
        for error in all {
            #expect(error.description == error.message)
            #expect(!error.message.contains("\u{2014}"))
        }
        #expect(Set(all.map(\.message)).count == all.count)
    }

    @Test func noticeTextsAreExact() {
        let expected: [MacRecordingNotice: String] = [
            .microphoneStopped: "The recording stopped because the microphone stopped sending audio. It may have been disconnected. What was recorded is saved.",
            .systemAudioStopped: "The recording stopped because system audio stopped arriving. What was recorded is saved.",
            .fileFailed: "The recording stopped because its file could not be written. What was recorded is saved.",
            .macWentToSleep: "The recording stopped because the Mac went to sleep. What was recorded is saved.",
            .waitingForMeetingsFolder: "earshot cannot find the meetings folder. Your recording is kept in earshot until you choose the folder again.",
            .deliveryFailed: "earshot could not move a recording into the meetings folder. It tries again the next time a recording stops or earshot starts.",
            .recoveredAfterClose: "A recording that was cut short when earshot closed has been saved.",
            .unfinishedCopyKept: "earshot found an unfinished copy of a recording in the meetings folder, in a hidden folder whose name starts with .earshot-incoming-. earshot left it alone. Check it before you delete it.",
        ]
        #expect(Set(MacRecordingNotice.allCases) == Set(expected.keys))
        for notice in MacRecordingNotice.allCases {
            #expect(notice.message == expected[notice])
            #expect(!notice.message.isEmpty)
            #expect(!notice.message.contains("\u{2014}"))
        }
        #expect(Set(MacRecordingNotice.allCases.map(\.message)).count == MacRecordingNotice.allCases.count)
    }
}
