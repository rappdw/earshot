import Foundation
import Testing
import EarshotCore

struct MacRecorderTextTests {
    // MARK: Menu-bar item

    @Test func idleAppearanceIsWaveformWithoutText() {
        let a = MenuBarAppearance.of(.idle)
        #expect(a.symbolName == "waveform")
        #expect(a.text == nil)
        #expect(a.accessibilityLabel == "SoundMargin")
        #expect(!a.isRecording)
    }

    @Test func recordingAppearanceShowsElapsed() {
        let a = MenuBarAppearance.of(.recording(elapsedSeconds: 61))
        #expect(a.symbolName == "record.circle.fill")
        #expect(a.text == "1:01")
        #expect(a.accessibilityLabel == "SoundMargin, recording, 1:01")
        #expect(a.isRecording)
        #expect(MenuBarAppearance.of(.recording(elapsedSeconds: 3_725)).text == "1:02:05")
    }

    @Test func startingAndSavingAppearances() {
        let starting = MenuBarAppearance.of(.starting)
        #expect(starting == MenuBarAppearance(symbolName: "record.circle", text: "Starting",
                                              accessibilityLabel: "SoundMargin, starting a recording", isRecording: true))
        let saving = MenuBarAppearance.of(.saving)
        #expect(saving == MenuBarAppearance(symbolName: "waveform", text: "Saving",
                                            accessibilityLabel: "SoundMargin, saving a recording", isRecording: false))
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
        form.refresh(settings: EarshotSettings(defaultContext: .personal), locked: false)
        #expect(form.destination == .context(.personal))
        form.refresh(settings: EarshotSettings(defaultContext: nil), locked: false)
        #expect(form.destination == .meetingsFolder)
        #expect(!form.destinationEdited)
    }

    @Test func chosenContextIsKept() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        form.choose(.meetingsFolder, locked: false)
        #expect(form.destinationEdited)
        form.refresh(settings: EarshotSettings(defaultContext: .personal), locked: false)
        #expect(form.destination == .meetingsFolder)
    }

    @Test func recordingEndedClearsTitleKeepsChoice() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        form.title = "Weekly sync"
        form.mode = .inPerson
        form.choose(.context(.personal), locked: false)
        form.recordingEnded()
        #expect(form.title == "")
        #expect(form.destination == .context(.personal))
        #expect(form.destinationEdited)
        #expect(form.mode == .inPerson)
        form.refresh(settings: EarshotSettings(defaultContext: .business), locked: false)
        #expect(form.destination == .context(.personal))
    }

    @Test func lockedFormKeepsDestination() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        let picked = form.choose(.context(.personal), locked: true)
        #expect(!picked)
        #expect(form.destination == .context(.business))
        #expect(!form.destinationEdited)
        form.refresh(settings: EarshotSettings(defaultContext: .personal), locked: true)
        #expect(form.destination == .context(.business))
    }

    @Test func meetingsFolderChoiceSurvivesRecording() {
        var form = RecorderForm.initial(settings: EarshotSettings(defaultContext: .business))
        form.choose(.meetingsFolder, locked: false)
        form.recordingEnded()
        #expect(form.destination == .meetingsFolder)
    }

    @Test func destinationTitles() {
        #expect(RecordingDestination.context(.business).title == "Business")
        #expect(RecordingDestination.context(.personal).title == "Personal")
        #expect(RecordingDestination.meetingsFolder.title == "Meetings folder")
    }

    // MARK: Texts

    @Test func startErrorTextsAreExact() {
        #expect(MacRecordingStartError.alreadyRecording.message == "A recording is already running.")
        #expect(MacRecordingStartError.microphoneDenied.message
                == "SoundMargin is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone.")
        #expect(MacRecordingStartError.noMicrophone.message
                == "There is no microphone to record from. Connect one, or choose one in SoundMargin's Settings.")
        #expect(MacRecordingStartError.microphoneNotConnected(name: "USB Camera").message
                == "The microphone \"USB Camera\" is not connected. Connect it, or choose another one in SoundMargin's Settings. Nothing was recorded.")
        #expect(MacRecordingStartError.systemAudioDenied.message
                == "SoundMargin is not allowed to record system audio. Allow it in System Settings, Privacy and Security, Screen and System Audio Recording, then try again.")
        #expect(MacRecordingStartError.couldNotStartCapture(status: 560947818).message
                == "SoundMargin could not start recording (status 560947818).")
        #expect(MacRecordingStartError.couldNotCreateFolder.message == "SoundMargin could not create the recording folder.")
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
            .waitingForMeetingsFolder: "SoundMargin cannot find the meetings folder. Your recording is kept in SoundMargin until you choose the folder again.",
            .deliveryFailed: "SoundMargin could not move a recording into the meetings folder. It tries again the next time a recording stops or SoundMargin starts.",
            .recoveredAfterClose: "A recording that was cut short when SoundMargin closed has been saved.",
            .unfinishedCopyKept: "SoundMargin found an unfinished copy of a recording in the meetings folder, in a hidden folder whose name starts with .earshot-incoming-. SoundMargin left it alone. Check it before you delete it.",
            .waitingForContextFolder: "A recording is kept in SoundMargin because its folder cannot be found. SoundMargin moves it there when the folder is back, or after you choose the folder again in Settings.",
        ]
        #expect(Set(MacRecordingNotice.allCases) == Set(expected.keys))
        for notice in MacRecordingNotice.allCases {
            #expect(notice.message == expected[notice])
            #expect(!notice.message.isEmpty)
            #expect(!notice.message.contains("\u{2014}"))
        }
        #expect(Set(MacRecordingNotice.allCases.map(\.message)).count == MacRecordingNotice.allCases.count)
    }

    @Test func silenceNotificationTexts() {
        let plain = MacRecordingWarning.silentMicrophone(deviceName: "Test Microphone")
        let other = MacRecordingWarning.silentMicrophoneOtherInUse(deviceName: "Test Microphone", otherName: "USB Camera")
        #expect(MacRecordingWarning.notificationTitle == "Your side of the call is not being heard")
        #expect(plain.notificationBody == "Test Microphone has sent no sound for 30 seconds. SoundMargin is still recording. Open SoundMargin in the menu bar to see more.")
        #expect(other.notificationBody == "Test Microphone has sent no sound for 30 seconds. Another app is using USB Camera. Open SoundMargin in the menu bar to switch to it.")
        #expect(other.message == "Test Microphone has sent no sound for 30 seconds, so your side of the call is not being heard. Another app is using USB Camera. SoundMargin is still recording.")
        #expect(MacRecordingWarning.switchButtonTitle(deviceName: "USB Camera") == "Switch to USB Camera")
        for text in [plain.message, plain.notificationBody, other.message, other.notificationBody,
                     MacRecordingWarning.notificationTitle] {
            #expect(!text.contains("\u{2014}"))
        }
    }
}
