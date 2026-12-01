import Foundation
import Testing
import EarshotCore

struct MeetingRecorderTests {
    private func dataBytes(_ h: RecorderHarness, _ folder: MeetingFolder) throws -> Int {
        try Data(contentsOf: folder.fileURL("far_remote.wav")).count - 44
    }

    @Test func startCreatesInPersonMeeting() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "Weekly sync")
        #expect(folder.name == "2026-11-28_090000_weekly-sync")
        #expect(folder.url.deletingLastPathComponent().standardizedFileURL == h.root.standardizedFileURL)
        let object = try #require(try MeetingFolder(url: folder.url).readRecord()).json
        #expect(object.entries.map(\.key) == [
            "title", "profile", "mode", "far_device", "near_device", "sample_rate", "far_channels",
            "near_channels", "started_at", "ended_at", "duration_sec", "stop_reason", "files"])
        #expect(object["title"] == .string("Weekly sync"))
        #expect(object["profile"] == .string("iphone"))
        #expect(object["mode"] == .string("in-person"))
        #expect(object["far_device"] == .string("Test Microphone"))
        #expect(object["near_device"] == .null)
        #expect(object["sample_rate"] == .int(16000))
        #expect(object["far_channels"] == .string("1"))
        #expect(object["near_channels"] == .null)
        #expect(object["started_at"] == .string("2026-11-28T09:00:00+0000"))
        #expect(object["ended_at"] == .null)
        #expect(object["duration_sec"] == .null)
        #expect(object["stop_reason"] == .null)
        let files = try #require(object["files"]?.objectValue)
        #expect(files["far_remote"] == .string("far_remote.wav"))
        #expect(files["near_me"] == .null)
        #expect(files["monitor_stereo"] == .null)
        #expect(RecordingFinisher.isUnfinished(folder))
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("far_remote.wav").path))
        _ = h.recorder.stop()
    }

    @Test func startTwiceInOneSecondMakesNewFolder() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "Weekly sync")
        h.recorder.append(sineSamples(seconds: 0.1))
        _ = h.recorder.stop()
        let second = try h.recorder.start(title: "Weekly sync")
        #expect(second.name == "2026-11-28_090000_weekly-sync-2")
        _ = h.recorder.stop()
    }

    @Test func startWhileRecordingIsRefused() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        #expect(throws: RecordingStartError.alreadyRecording) { try h.recorder.start(title: "B") }
        #expect(h.folders.count == 1)
        _ = h.recorder.stop()
    }

    @Test func startRefusedWhenStorageLow() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        h.setFree(150_000_000)
        #expect(throws: RecordingStartError.notEnoughSpace) { try h.recorder.start(title: "A") }
        #expect(h.folders.isEmpty)
        #expect(h.input.calls.isEmpty)
        h.setFree(nil)
        _ = try h.recorder.start(title: "A")
        _ = h.recorder.stop()
    }

    @Test func startFailureLeavesNoFolder() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        h.input.failNextStarts(1)
        #expect(throws: RecordingStartError.couldNotStartMicrophone) { try h.recorder.start(title: "A") }
        #expect(h.folders.isEmpty)
        #expect(h.input.ends == 1)
        #expect(h.recorder.status().phase == .idle)
        _ = try h.recorder.start(title: "A")
        #expect(h.recorder.status().phase == .recording)
        _ = h.recorder.stop()
    }

    @Test func pauseAndResumeRestartCapture() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        h.recorder.append(sineSamples(seconds: 1))
        h.recorder.pause()
        #expect(h.input.stops == 1)
        #expect(h.recorder.status().phase == .paused)
        h.recorder.append(sineSamples(seconds: 1))
        #expect(h.recorder.status().frames == 16_000)
        h.recorder.resume()
        #expect(h.input.starts == 2)
        #expect(h.recorder.status().phase == .recording)
        h.recorder.append(sineSamples(seconds: 1))
        _ = h.recorder.stop()
        #expect(try dataBytes(h, folder) == 64_000)
    }

    @Test func elapsedCountsRecordedAudioOnly() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        h.recorder.append(sineSamples(seconds: 1))
        h.recorder.pause()
        h.recorder.append(sineSamples(seconds: 1))
        h.clock.advance(by: 30)
        h.recorder.resume()
        h.recorder.append(sineSamples(seconds: 1))
        #expect(h.recorder.status().elapsedSeconds == 2)
        _ = h.recorder.stop()
        #expect(try dataBytes(h, folder) == 64_000)
    }

    @Test func titleEditedDuringRecordingIsSaved() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "Weekly sync")
        h.recorder.append(sineSamples(seconds: 1))
        h.recorder.setTitle("Weekly sync notes")
        _ = h.recorder.stop()
        #expect(try h.record(in: folder.name).title == "Weekly sync notes")
        #expect(folder.name.hasSuffix("_weekly-sync"))
    }

    @Test func levelFollowsInput() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.append(sineSamples(seconds: 0.5, amplitude: 16384))
        let level = h.recorder.takeLevel()
        #expect(abs(level.peakDB - -6.02) < 0.1)
        #expect(h.recorder.takeLevel() == .silent)
        _ = h.recorder.stop()
    }

    @Test func stopWritesEndedRecord() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        h.recorder.append(sineSamples(seconds: 3))
        h.clock.advance(by: 5)
        let result = h.recorder.stop()
        #expect(result == .saved(folder: folder, frames: 48_000, reason: .manual))
        let record = try h.record(in: folder.name)
        #expect(record.endedAt == FakeClock.defaultStart.addingTimeInterval(5))
        #expect(record.durationSeconds == 3)
        #expect(record.stopReason == "manual")
        #expect(h.input.stops == 1)
        #expect(h.input.ends == 1)
        #expect(RecordingFinisher.isUnfinished(folder))
        #expect(h.recorder.status().phase == .idle)
    }

    @Test func stopWithNoAudioDiscardsFolder() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        #expect(h.recorder.stop() == .discarded)
        #expect(h.folders.isEmpty)
    }

    @Test func protectsFolderBeforeWritingFiles() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        let calls = h.protections
        #expect(calls.count == 1)
        #expect(calls.first?.url.standardizedFileURL == folder.url.standardizedFileURL)
        #expect(calls.first?.names == [])
        _ = h.recorder.stop()
    }

    @Test func lowStorageWarnsThenRequestsStop() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        h.setFree(300_000_000)
        h.recorder.append(sineSamples(seconds: 10))
        #expect(h.recorder.status().notice == nil)
        h.setFree(150_000_000)
        h.recorder.append(sineSamples(seconds: 10))
        #expect(h.recorder.status().notice == .storageLow)
        #expect(h.stopRequests.isEmpty)
        h.setFree(40_000_000)
        h.recorder.append(sineSamples(seconds: 10))
        #expect(h.stopRequests == [.lowStorage])
        h.recorder.append(sineSamples(seconds: 10))
        #expect(h.stopRequests == [.lowStorage])
        let result = h.recorder.stop()
        #expect(result == .saved(folder: folder, frames: 640_000, reason: .lowStorage))
        #expect(try h.record(in: folder.name).stopReason == "low-storage")
    }

    @Test func fileLimitRequestsStop() throws {
        let h = try RecorderHarness(maxDataBytes: 32_000)
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        for _ in 0..<3 { h.recorder.append(sineSamples(seconds: 0.5)) }
        #expect(h.stopRequests == [.recorderExited])
        let result = h.recorder.stop()
        #expect(result == .saved(folder: folder, frames: 16_000, reason: .recorderExited))
        #expect(try dataBytes(h, folder) == 32_000)
    }

    @Test func logsCarryNoContent() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "Weekly sync")
        h.recorder.append(sineSamples(seconds: 1))
        h.recorder.interruptionBegan()
        h.recorder.interruptionEnded(shouldResume: true)
        h.recorder.pause()
        h.recorder.resume()
        _ = h.recorder.stop()
        let entries = h.logs.entries
        #expect(!entries.isEmpty)
        for entry in entries {
            for banned in ["Weekly", "weekly-sync", h.root.path, folder.name, "Test Microphone"] {
                #expect(!entry.message.contains(banned), "a log line holds \(banned)")
            }
        }
    }
}
