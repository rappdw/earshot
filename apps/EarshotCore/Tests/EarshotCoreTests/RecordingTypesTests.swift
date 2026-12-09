import Foundation
import Testing
import EarshotCore

struct RecordingTypesTests {
    @Test func elapsedText() {
        #expect(RecordingTimeText.elapsed(0) == "0:00")
        #expect(RecordingTimeText.elapsed(59.9) == "0:59")
        #expect(RecordingTimeText.elapsed(61) == "1:01")
        #expect(RecordingTimeText.elapsed(3599) == "59:59")
        #expect(RecordingTimeText.elapsed(3600) == "1:00:00")
        #expect(RecordingTimeText.elapsed(7322) == "2:02:02")
        #expect(RecordingTimeText.elapsed(-1) == "0:00")
        #expect(RecordingTimeText.elapsed(.nan) == "0:00")
        #expect(RecordingTimeText.elapsed(.infinity) == "0:00")
    }

    @Test func microphoneGate() {
        #expect(MicrophoneGate.decide(.undetermined) == .ask)
        #expect(MicrophoneGate.decide(.denied) == .refuse)
        #expect(MicrophoneGate.decide(.granted) == .proceed)
    }

    @Test func deniedMessageSaysHowToEnable() {
        let text = RecordingStartError.microphoneDenied.message
        #expect(text.contains("Open Settings"))
        #expect(text.contains("Microphone"))
    }

    @Test func storageLevels() {
        #expect(RecordingStorage.level(availableBytes: nil) == .ok)
        #expect(RecordingStorage.level(availableBytes: 200_000_000) == .ok)
        #expect(RecordingStorage.level(availableBytes: 199_999_999) == .low)
        #expect(RecordingStorage.level(availableBytes: 50_000_000) == .low)
        #expect(RecordingStorage.level(availableBytes: 49_999_999) == .critical)
        #expect(RecordingStorage.canStart(availableBytes: nil))
        #expect(RecordingStorage.canStart(availableBytes: 200_000_000))
        #expect(!RecordingStorage.canStart(availableBytes: 199_999_999))
    }

    @Test func phoneMeetingsRoot() {
        let support = URL(fileURLWithPath: "/data/Library/Application Support", isDirectory: true)
        let root = PhoneMeetingsLocation.root(applicationSupport: support)
        #expect(root.path == "/data/Library/Application Support/Meetings")
        #expect(PhoneMeetingsLocation.folderName == "Meetings")
    }

    @Test func messagesArePlainAndDistinct() {
        let expected: [RecordingNotice: String] = [
            .waitingForInterruption: "Recording is paused while another app uses the microphone. It continues when that ends.",
            .tapResumeAfterInterruption: "Recording is paused because another app used the microphone. Tap Resume to continue.",
            .couldNotResume: "SoundMargin could not restart the microphone. It tries again when you open SoundMargin, or tap Resume.",
            .storageLow: "Storage is almost full. SoundMargin stops the recording before it runs out.",
            .stoppedLowStorage: "The recording stopped because storage is almost full. What was recorded is saved.",
            .stoppedRecorderFailed: "The recording stopped because the microphone or the file failed. What was recorded is saved.",
            .recoveredAfterClose: "A recording that was cut short when SoundMargin closed has been saved.",
        ]
        let startErrors: [RecordingStartError: String] = [
            .alreadyRecording: "A recording is already running.",
            .microphoneDenied: "SoundMargin is not allowed to use the microphone. Tap Open Settings and turn on Microphone.",
            .notEnoughSpace: "There is not enough free space to record. Free at least 200 MB and try again.",
            .couldNotStartMicrophone: "SoundMargin could not start the microphone. If a call is active, end it and try again.",
            .couldNotCreateFolder: "SoundMargin could not create the meeting folder.",
        ]
        var all: [String] = []
        for notice in RecordingNotice.allCases {
            #expect(notice.message == expected[notice])
            all.append(notice.message)
        }
        for error in RecordingStartError.allCases {
            #expect(error.message == startErrors[error])
            #expect(error.description == error.message)
            all.append(error.message)
        }
        #expect(Set(all).count == all.count)
        #expect(all.allSatisfy { !$0.isEmpty && !$0.contains("\u{2014}") && !$0.contains("\u{2013}") })
    }

    @Test func phaseNames() {
        #expect(RecordingPhase.idle.name == .idle)
        #expect(RecordingPhase.recording.name == .recording)
        #expect(RecordingPhase.paused.name == .paused)
        #expect(RecordingPhase.interrupted(autoResume: false).name == .interrupted)
        #expect(RecordingStopReason.lowStorage.rawValue == "low-storage")
        #expect(RecordingStopReason.recorderExited.rawValue == "recorder-exited")
    }

    @Test func setFilesKeepsPosition() throws {
        var record = MeetingRecord.newRecording(
            title: "t", mode: .inPerson, profile: "iphone", farDevice: "d", nearDevice: nil,
            sampleRate: 16000, farChannels: 1, nearChannels: nil, startedAt: FakeClock.defaultStart,
            endedAt: nil, durationSeconds: nil, stopReason: nil,
            files: MeetingRecord.Files(farRemote: "far_remote.wav"), timeZone: TimeZone(identifier: "UTC")!)
        record[field: "extra"] = .string("x")
        let before = record.json.entries.map(\.key)
        record.setFiles(MeetingRecord.Files(farRemote: "far_remote.flac"))
        #expect(record.json.entries.map(\.key) == before)
        #expect(before.last == "extra")
        #expect(record.files == MeetingRecord.Files(farRemote: "far_remote.flac"))
        let files = try #require(record.json["files"]?.objectValue)
        #expect(files.entries.map(\.key) == ["far_remote", "near_me", "monitor_stereo"])
    }

    @Test func pcm16LevelScale() {
        var full = LevelAccumulator()
        full.add(pcm16: [Int16.max])
        #expect(abs(full.take().peakDB) < 0.001)
        var low = LevelAccumulator()
        low.add(pcm16: [Int16.min])
        #expect(low.take().peakDB == 0)
        var zeros = LevelAccumulator()
        zeros.add(pcm16: [0, 0, 0])
        #expect(zeros.take() == .silent)
    }
}
