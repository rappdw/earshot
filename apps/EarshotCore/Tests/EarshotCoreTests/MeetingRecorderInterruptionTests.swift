import Foundation
import Testing
import EarshotCore

struct MeetingRecorderInterruptionTests {
    @Test func interruptionPausesAndResumesSameMeeting() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(title: "A")
        h.recorder.append(sineSamples(seconds: 1))
        h.recorder.interruptionBegan()
        #expect(h.recorder.status().phase == .interrupted(autoResume: true))
        #expect(h.input.stops == 1)
        #expect(h.recorder.status().notice == .waitingForInterruption)
        h.recorder.append(sineSamples(seconds: 1))
        h.recorder.interruptionEnded(shouldResume: true)
        #expect(h.recorder.status().phase == .recording)
        #expect(h.recorder.status().notice == nil)
        #expect(h.input.starts == 2)
        h.recorder.append(sineSamples(seconds: 1))
        _ = h.recorder.stop()
        #expect(h.folders == [folder.name])
        #expect(try h.record(in: folder.name).durationSeconds == 2)
        #expect(try Data(contentsOf: folder.fileURL("far_remote.wav")).count == 44 + 64_000)
    }

    @Test func endedWithoutResumeHintWaitsForResume() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.interruptionBegan()
        h.recorder.interruptionEnded(shouldResume: false)
        #expect(h.recorder.status().phase == .interrupted(autoResume: false))
        #expect(h.recorder.status().notice == .tapResumeAfterInterruption)
        #expect(h.input.starts == 1)
        h.recorder.appBecameActive()
        #expect(h.recorder.status().phase == .interrupted(autoResume: false))
        #expect(h.input.starts == 1)
        h.recorder.resume()
        #expect(h.recorder.status().phase == .recording)
        #expect(h.input.starts == 2)
        _ = h.recorder.stop()
    }

    @Test func failedRestartRetriesWhenActive() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.interruptionBegan()
        h.input.failNextStarts(1)
        h.recorder.interruptionEnded(shouldResume: true)
        #expect(h.recorder.status().phase == .interrupted(autoResume: true))
        #expect(h.recorder.status().notice == .couldNotResume)
        h.recorder.appBecameActive()
        #expect(h.recorder.status().phase == .recording)
        #expect(h.recorder.status().notice == nil)
        #expect(h.input.starts == 3)
        _ = h.recorder.stop()
    }

    @Test func interruptionWhilePausedStaysPaused() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.pause()
        let calls = h.input.calls
        h.recorder.interruptionBegan()
        h.recorder.interruptionEnded(shouldResume: true)
        h.recorder.appBecameActive()
        #expect(h.recorder.status().phase == .paused)
        #expect(h.input.calls == calls)
        _ = h.recorder.stop()
    }

    @Test func pauseDuringInterruptionStopsAutoResume() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.interruptionBegan()
        h.recorder.pause()
        #expect(h.recorder.status().phase == .paused)
        #expect(h.recorder.status().notice == nil)
        h.recorder.interruptionEnded(shouldResume: true)
        #expect(h.recorder.status().phase == .paused)
        #expect(h.input.starts == 1)
        _ = h.recorder.stop()
    }

    @Test func inputChangeRestartsCapture() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.inputConfigurationChanged()
        #expect(Array(h.input.calls.suffix(2)) == ["stop", "start"])
        #expect(h.recorder.status().phase == .recording)
        h.input.failNextStarts(1)
        h.recorder.inputConfigurationChanged()
        #expect(h.recorder.status().phase == .interrupted(autoResume: true))
        #expect(h.recorder.status().notice == .couldNotResume)
        _ = h.recorder.stop()
    }

    @Test func inputChangeWhenPausedDoesNothing() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.pause()
        let calls = h.input.calls
        h.recorder.inputConfigurationChanged()
        #expect(h.input.calls == calls)
        #expect(h.recorder.status().phase == .paused)
        _ = h.recorder.stop()
    }

    @Test func mediaServicesResetWaitsForResume() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(title: "A")
        h.recorder.mediaServicesReset()
        #expect(h.recorder.status().phase == .interrupted(autoResume: false))
        #expect(h.recorder.status().notice == .tapResumeAfterInterruption)
        h.recorder.interruptionEnded(shouldResume: true)
        h.recorder.appBecameActive()
        #expect(h.recorder.status().phase == .interrupted(autoResume: false))
        #expect(h.input.starts == 1)
        h.recorder.resume()
        #expect(h.recorder.status().phase == .recording)
        _ = h.recorder.stop()
    }

    @Test func controlsWhenIdleDoNothing() throws {
        let h = try RecorderHarness()
        defer { h.cleanUp() }
        h.recorder.pause()
        h.recorder.resume()
        h.recorder.interruptionBegan()
        h.recorder.interruptionEnded(shouldResume: true)
        h.recorder.appBecameActive()
        h.recorder.inputConfigurationChanged()
        h.recorder.mediaServicesReset()
        h.recorder.setTitle("x")
        h.recorder.append(sineSamples(seconds: 1))
        #expect(h.input.calls.isEmpty)
        #expect(h.recorder.status() == RecordingStatus(phase: .idle, frames: 0, folderName: nil, notice: nil))
        #expect(h.recorder.stop() == .notRecording)
        #expect(h.input.calls.isEmpty)
        #expect(h.folders.isEmpty)
    }
}
