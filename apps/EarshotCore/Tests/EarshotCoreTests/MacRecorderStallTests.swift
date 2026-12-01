import Foundation
import Testing
import EarshotCore

struct MacRecorderStallTests {
    private let t0 = FakeClock.defaultStart

    @Test func microphoneStallStopsCall() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        h.clock.set(now: t0.addingTimeInterval(4.9))
        h.push(seconds: 0.1, channel: .far)
        h.recorder.checkInputs()
        #expect(h.stopRequests.isEmpty)
        h.clock.set(now: t0.addingTimeInterval(5))
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.reason == .recorderExited)
        #expect(h.stopRequests.first?.notice == .microphoneStopped)
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        _ = h.recorder.stop()
    }

    @Test func systemAudioStallStopsCall() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        h.clock.set(now: t0.addingTimeInterval(4.9))
        h.push(seconds: 0.1, channel: .near)
        h.recorder.checkInputs()
        #expect(h.stopRequests.isEmpty)
        h.clock.set(now: t0.addingTimeInterval(5))
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.reason == .recorderExited)
        #expect(h.stopRequests.first?.notice == .systemAudioStopped)
        _ = h.recorder.stop()
    }

    @Test func inPersonStallIsTheMicrophone() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request(mode: .inPerson))
        h.push(seconds: 1, channel: .far)
        h.clock.set(now: t0.addingTimeInterval(5))
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.notice == .microphoneStopped)
        _ = h.recorder.stop()
    }

    @Test func baselineIsWhenCaptureStarted() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.input.advanceClockOnStart(by: 40)
        _ = try h.recorder.start(h.request())
        h.recorder.checkInputs()
        #expect(h.stopRequests.isEmpty)
        // Silence from the start of capture still counts.
        h.clock.advance(by: 5)
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        _ = h.recorder.stop()
    }

    @Test func inputLostRequestsStop() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        h.recorder.inputLost(.microphone)
        h.recorder.inputLost(.microphone)
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.reason == .recorderExited)
        #expect(h.stopRequests.first?.notice == .microphoneStopped)
        let result = h.recorder.stop()
        #expect(result == .saved(folder: folder, frames: 16_000, reason: .recorderExited, notice: .microphoneStopped))
        let record = try h.record(at: folder)
        #expect(record.stopReason == "recorder-exited")
    }

    @Test func firstRequestWins() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        h.recorder.inputLost(.systemAudio)
        let result = h.recorder.stop(reason: .interrupted, notice: .macWentToSleep)
        #expect(result == .saved(folder: folder, frames: 16_000, reason: .recorderExited, notice: .systemAudioStopped))
        let record = try h.record(at: folder)
        #expect(record.stopReason == "recorder-exited")
    }

    @Test func secondLossDoesNotReplaceTheFirst() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        h.recorder.inputLost(.systemAudio)
        h.recorder.inputLost(.microphone)
        h.clock.set(now: t0.addingTimeInterval(60))
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.notice == .systemAudioStopped)
        let result = h.recorder.stop()
        #expect(result == .saved(folder: folder, frames: 16_000, reason: .recorderExited, notice: .systemAudioStopped))
    }

    @Test func writeFailureRequestsStop() throws {
        let h = try MacRecorderHarness(maxDataBytes: 32_000)
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request(mode: .inPerson))
        h.push(seconds: 0.9, channel: .far)
        #expect(h.stopRequests.isEmpty)
        // 0.2 s no longer fits in the file: the write fails and a stop is requested.
        h.recorder.append(sineSamples(seconds: 0.2), channel: .far)
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.reason == .recorderExited)
        #expect(h.stopRequests.first?.notice == .fileFailed)
        // Nothing more is written after a failure, even what would still fit.
        h.recorder.append(sineSamples(seconds: 0.05), channel: .far)
        #expect(h.recorder.status().frames == 14_400)
        #expect(h.stopRequests.count == 1)
        _ = h.recorder.stop()
    }

    @Test func emptyAppendsAreNotAudio() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        _ = try h.recorder.start(h.request(mode: .inPerson))
        h.push(seconds: 1, channel: .far)
        h.clock.set(now: t0.addingTimeInterval(4.9))
        h.recorder.append([], channel: .far)
        h.clock.set(now: t0.addingTimeInterval(5))
        h.recorder.checkInputs()
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.notice == .microphoneStopped)
        _ = h.recorder.stop()
    }

    @Test func checksDoNothingWhenIdle() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.clock.advance(by: 100)
        h.recorder.checkInputs()
        h.recorder.inputLost(.microphone)
        #expect(h.stopRequests.isEmpty)
        // Nor does a stale loss carry into the next recording.
        _ = try h.recorder.start(h.request())
        h.push(seconds: 1, channel: .near)
        h.push(seconds: 1, channel: .far)
        let result = h.recorder.stop()
        guard case .saved(_, _, let reason, let notice) = result else {
            Issue.record("expected a saved recording")
            return
        }
        #expect(reason == .manual)
        #expect(notice == nil)
    }
}
