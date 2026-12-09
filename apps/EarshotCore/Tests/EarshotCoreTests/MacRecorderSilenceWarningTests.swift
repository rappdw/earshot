import Foundation
import Testing
import EarshotCore

struct MacRecorderSilenceWarningTests {
    private let n = 480_000
    private let warning = MacRecordingWarning.silentMicrophone(deviceName: "Test Microphone")

    private func feed(_ h: MacRecorderHarness, _ channel: MeetingChannel, value: Int16, frames: Int) {
        var left = frames
        while left > 0 {
            let count = min(left, 1_600)
            h.recorder.append([Int16](repeating: value, count: count), channel: channel)
            left -= count
        }
    }

    private func started(mode: CaptureMode = .call, microphone: MicrophoneChoice = .automatic) throws -> MacRecorderHarness {
        let h = try MacRecorderHarness()
        _ = try h.recorder.start(h.request(mode: mode, microphone: microphone))
        return h
    }

    @Test func silentNearFor30sWarns() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, .far, value: 1000, frames: n)
        feed(h, .near, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning == warning)
    }

    @Test func notBefore30s() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, .near, value: 0, frames: n - 1)
        #expect(h.recorder.status().silenceWarning == nil)
        feed(h, .near, value: 0, frames: 1)
        #expect(h.recorder.status().silenceWarning == warning)
    }

    @Test func thresholdMatchesEarmark() throws {
        #expect(MacRecorder.isSilentPeak(magnitude: 0))
        #expect(MacRecorder.isSilentPeak(magnitude: 10))
        #expect(!MacRecorder.isSilentPeak(magnitude: 11))
        #expect(!MacRecorder.isSilentPeak(magnitude: 32768))
        #expect(MacRecorder.silenceWarningPeakDBFS == -70.0)
        #expect(MacRecorder.silenceWarningSeconds == 30)

        let quiet = try started()
        defer { quiet.cleanUp() }
        var batch = [Int16](repeating: 10, count: 1_600)
        for i in stride(from: 1, to: batch.count, by: 2) { batch[i] = -10 }
        for _ in 0..<(n / 1_600) { quiet.recorder.append(batch, channel: .near) }
        #expect(quiet.recorder.status().silenceWarning == warning)

        let loud = try started()
        defer { loud.cleanUp() }
        var batch11 = [Int16](repeating: 11, count: 1_600)
        for i in stride(from: 1, to: batch11.count, by: 2) { batch11[i] = -11 }
        for _ in 0..<(n / 1_600) { loud.recorder.append(batch11, channel: .near) }
        #expect(loud.recorder.status().silenceWarning == nil)
    }

    @Test func loudestInt16DoesNotTrap() throws {
        let h = try started()
        defer { h.cleanUp() }
        h.recorder.append([0, Int16.min, 0], channel: .near)
        feed(h, .near, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning == nil)
    }

    @Test func clearsWhenSoundArrivesAndStaysCleared() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, .near, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning == warning)
        h.recorder.append([500], channel: .near)
        #expect(h.recorder.status().silenceWarning == nil)
        feed(h, .near, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning == nil)
    }

    @Test func soundBefore30sNeverWarns() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, .near, value: 0, frames: 100)
        h.recorder.append([2000], channel: .near)
        feed(h, .near, value: 0, frames: 2 * n)
        #expect(h.recorder.status().silenceWarning == nil)
    }

    @Test func warningNeverStops() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, .far, value: 1000, frames: n)
        feed(h, .near, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning == warning)
        h.clock.advance(by: 1)
        h.recorder.checkInputs()
        #expect(h.stopRequests.isEmpty)
        #expect(h.recorder.status().phase == .recording)
    }

    @Test func inPersonNeverWarns() throws {
        let h = try started(mode: .inPerson)
        defer { h.cleanUp() }
        feed(h, .far, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning == nil)
    }

    @Test func anyMicrophoneChoiceWarns() throws {
        for choice in [MicrophoneChoice.device(uid: "usb-1", name: "USB Camera"), .systemDefault, .automatic] {
            let h = try started(microphone: choice)
            defer { h.cleanUp() }
            feed(h, .near, value: 0, frames: n)
            #expect(h.recorder.status().silenceWarning == warning)
        }
    }

    @Test func clearedAfterStop() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, .far, value: 1000, frames: n)
        feed(h, .near, value: 0, frames: n)
        _ = h.recorder.stop()
        #expect(h.recorder.status().silenceWarning == nil)
        _ = try h.recorder.start(h.request())
        h.push(seconds: 31, channel: .near)
        #expect(h.recorder.status().silenceWarning == nil)
    }

    @Test func warningMessage() {
        #expect(MacRecordingWarning.silentMicrophone(deviceName: "MacBook Air Microphone").message
                == "MacBook Air Microphone has sent no sound for 30 seconds, so your side of the call is not being heard. SoundMargin is still recording. Check the microphone (is the Mac's lid closed?), or stop and choose another microphone in SoundMargin's Settings.")
    }
}
