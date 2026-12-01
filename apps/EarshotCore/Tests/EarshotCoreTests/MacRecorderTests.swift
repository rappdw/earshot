import Foundation
import Testing
import EarshotCore

struct MacRecorderTests {
    private let expectedKeys = [
        "title", "profile", "mode", "far_device", "near_device", "sample_rate", "far_channels",
        "near_channels", "started_at", "ended_at", "duration_sec", "stop_reason", "files"]

    private func names(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    @Test func startCreatesCallRecording() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        #expect(folder.name == "2026-11-28_090000_weekly-sync")
        #expect(folder.url.deletingLastPathComponent().standardizedFileURL
                == h.staging.parent(for: .context(.business)).standardizedFileURL)
        #expect(names(folder.url) == [".earshot-recording", "far_remote.wav", "meeting.json", "near_me.wav"])
        #expect(RecordingFinisher.isUnfinished(folder))
        let object = try h.record(at: folder).json
        #expect(object.entries.map(\.key) == expectedKeys)
        #expect(object["title"] == .string("Weekly sync"))
        #expect(object["profile"] == .string("mac"))
        #expect(object["mode"] == .string("call"))
        #expect(object["far_device"] == .string("System audio"))
        #expect(object["near_device"] == .string("Test Microphone"))
        #expect(object["sample_rate"] == .int(16000))
        #expect(object["far_channels"] == .string("1"))
        #expect(object["near_channels"] == .string("1"))
        #expect(object["started_at"] == .string("2026-11-28T09:00:00+0000"))
        #expect(object["ended_at"] == .null)
        #expect(object["duration_sec"] == .null)
        #expect(object["stop_reason"] == .null)
        let files = try #require(object["files"]?.objectValue)
        #expect(files["far_remote"] == .string("far_remote.wav"))
        #expect(files["near_me"] == .string("near_me.wav"))
        #expect(files["monitor_stereo"] == .null)
        #expect(h.input.mode == .call)
        #expect(h.recorder.status().phase == .recording)
        _ = h.recorder.stop()
    }

    @Test func startCreatesInPersonRecording() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request(mode: .inPerson, destination: .context(.personal)))
        #expect(folder.url.deletingLastPathComponent().standardizedFileURL
                == h.staging.parent(for: .context(.personal)).standardizedFileURL)
        #expect(names(folder.url) == [".earshot-recording", "far_remote.wav", "meeting.json"])
        let object = try h.record(at: folder).json
        #expect(object.entries.map(\.key) == expectedKeys)
        #expect(object["mode"] == .string("in-person"))
        #expect(object["profile"] == .string("mac"))
        #expect(object["far_device"] == .string("Test Microphone"))
        #expect(object["near_device"] == .null)
        #expect(object["far_channels"] == .string("1"))
        #expect(object["near_channels"] == .null)
        let files = try #require(object["files"]?.objectValue)
        #expect(files["far_remote"] == .string("far_remote.wav"))
        #expect(files["near_me"] == .null)
        _ = h.recorder.stop()
    }

    @Test func startCreatesFolderUnderMeetingsFolderDestinationRoot() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request(title: "", destination: .meetingsFolder))
        #expect(folder.name == "2026-11-28_090000")
        #expect(folder.url.deletingLastPathComponent().lastPathComponent == "root")
        _ = h.recorder.stop()
    }

    @Test func stopWritesEndedRecord() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 3, channel: .far)
        h.clock.advance(by: 5)
        let result = h.recorder.stop()
        #expect(result == .saved(folder: folder, frames: 48_000, reason: .manual, notice: nil))
        #expect(h.input.stops == 1)
        let record = try h.record(at: folder)
        #expect(record.endedAtText == "2026-11-28T09:00:05+0000")
        #expect(record.durationSeconds == 3)
        #expect(record.stopReason == "manual")
        #expect(record.startedAtText == "2026-11-28T09:00:00+0000")
        #expect(h.recorder.status().phase == .idle)
        // The WAVs are closed with exact sizes.
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("near_me.wav")) == 1.0)
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("far_remote.wav")) == 3.0)
    }

    @Test func stopReasonIsPassedThrough() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request(mode: .inPerson))
        h.push(seconds: 1, channel: .far)
        let result = h.recorder.stop(reason: .interrupted, notice: .macWentToSleep)
        #expect(result == .saved(folder: folder, frames: 16_000, reason: .interrupted, notice: .macWentToSleep))
        let record = try h.record(at: folder)
        #expect(record.stopReason == "interrupted")
    }

    @Test func killedRecordingHasValidWAVs() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 2.5, channel: .near)
        h.push(seconds: 2.5, channel: .far)
        // Never stopped: the files are as a kill leaves them.
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("near_me.wav")) == 2.5)
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("far_remote.wav")) == 2.5)
        _ = h.recorder.stop()
    }

    @Test func startPassesMicrophoneChoice() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let choice = MicrophoneChoice.device(uid: "usb-1", name: "USB Camera")
        _ = try h.recorder.start(h.request(microphone: choice))
        #expect(h.input.microphone == choice)
        #expect(h.input.starts == 1)
        _ = h.recorder.stop()
    }

    @Test func startRefusalLeavesNothing() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.input.failNextStart(with: .microphoneNotConnected(name: "USB Camera"))
        #expect(throws: MacRecordingStartError.microphoneNotConnected(name: "USB Camera")) {
            try h.recorder.start(h.request())
        }
        #expect(h.stagedFolder() == [])
        #expect(h.recorder.status().phase == .idle)
        // A second start works.
        let folder = try h.recorder.start(h.request())
        #expect(folder.name == "2026-11-28_090000_weekly-sync")
        _ = h.recorder.stop()
    }

    @Test func unknownStartFailureBecomesStatusZeroAndLeavesNothing() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.input.failNextStartWithUnknownError()
        #expect(throws: MacRecordingStartError.couldNotStartCapture(status: 0)) {
            try h.recorder.start(h.request())
        }
        #expect(h.stagedFolder() == [])
        #expect(h.recorder.status().phase == .idle)
    }

    @Test func aSecondStartWithTheSameNameTakesTheNextFreeName() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        // The clock does not move: both recordings start in the same second.
        let first = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 2, channel: .far)
        _ = h.recorder.stop()
        let wavBefore = try Data(contentsOf: first.fileURL("far_remote.wav"))
        let recordBefore = try Data(contentsOf: first.fileURL("meeting.json"))

        let second = try h.recorder.start(h.request())
        #expect(first.name == "2026-11-28_090000_weekly-sync")
        #expect(second.name == "2026-11-28_090000_weekly-sync-2")
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        _ = h.recorder.stop()

        #expect(h.stagedFolder() == [first.name, second.name])
        #expect(try Data(contentsOf: first.fileURL("far_remote.wav")) == wavBefore)
        #expect(try Data(contentsOf: first.fileURL("meeting.json")) == recordBefore)
        #expect(AudioHeader.durationSeconds(of: first.fileURL("far_remote.wav")) == 2.0)
        #expect(AudioHeader.durationSeconds(of: second.fileURL("far_remote.wav")) == 1.0)
    }

    @Test func stopWithNoAudioDiscards() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request())
        #expect(h.recorder.stop() == .discarded)
        #expect(h.stagedFolder() == [])
        #expect(h.recorder.status().phase == .idle)
    }

    @Test func startWhileRecordingIsRefused() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request(title: "A"))
        #expect(throws: MacRecordingStartError.alreadyRecording) { try h.recorder.start(h.request(title: "B")) }
        #expect(h.stagedFolder().count == 1)
        #expect(h.input.starts == 1)
        _ = h.recorder.stop()
    }

    @Test func stopWhenIdleIsNotRecording() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        #expect(h.recorder.stop() == .notRecording)
        #expect(h.input.stops == 0)
    }

    @Test func appendsWhenIdleAreDropped() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.push(seconds: 1, channel: .far)
        #expect(h.recorder.status().frames == 0)
        let folder = try h.recorder.start(h.request(mode: .inPerson))
        h.push(seconds: 1, channel: .far)
        // A channel the mode does not have is dropped.
        h.push(seconds: 1, channel: .near)
        #expect(h.recorder.status().frames == 16_000)
        _ = h.recorder.stop()
        h.push(seconds: 1, channel: .far)
        #expect(AudioHeader.durationSeconds(of: folder.fileURL("far_remote.wav")) == 1.0)
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL("near_me.wav").path))
    }

    @Test func statusReportsLongestChannelAndFolder() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 2, channel: .far)
        let status = h.recorder.status()
        #expect(status == MacRecordingStatus(phase: .recording, frames: 32_000, folderName: folder.name, mode: .call))
        #expect(status.elapsedSeconds == 2)
        _ = h.recorder.stop()
    }

    @Test func logsCarryNoContent() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        h.clock.set(now: FakeClock.defaultStart.addingTimeInterval(60))
        h.recorder.checkInputs()
        _ = h.recorder.stop(reason: .manual)
        _ = try MacRecordingFinisher.finish(folder, encoder: h.encoder, timeZone: h.timeZone, now: h.clock.now())
        let entries = h.logs.entries
        #expect(!entries.isEmpty)
        let forbidden = ["Weekly", "weekly-sync", h.staging.url.path, "Test Microphone", h.base.path]
        for entry in entries {
            for word in forbidden {
                #expect(!entry.message.contains(word), "a log line holds content")
            }
        }
    }
}
