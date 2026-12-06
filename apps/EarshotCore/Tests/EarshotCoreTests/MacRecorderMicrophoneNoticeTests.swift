import Foundation
import Testing
import EarshotCore

struct MacRecorderMicrophoneNoticeTests {
    @Test func noticeIsInStatusWhileRecording() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let notice = CallMicrophoneNotice.noCallMicrophone(deviceName: "Built-in Microphone")
        h.input.noticeOnNextStart(notice)
        _ = try h.recorder.start(h.request(microphone: .automatic))
        #expect(h.recorder.status().microphoneNotice == notice)
        #expect(h.input.microphone == .automatic)
    }

    @Test func noticeClearsAfterStop() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        h.input.noticeOnNextStart(.severalInUse(deviceName: "USB Camera"))
        _ = try h.recorder.start(h.request(microphone: .automatic))
        h.push(seconds: 1, channel: .far)
        h.push(seconds: 1, channel: .near)
        _ = h.recorder.stop()
        #expect(h.recorder.status().microphoneNotice == nil)
    }

    @Test func nearDeviceIsTheResolvedName() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let folder = try h.recorder.start(h.request(microphone: .automatic))
        #expect(try h.record(at: folder).nearDevice == "Test Microphone")
    }

    @Test func choiceIsReadOnceAtStart() throws {
        let h = try MacRecorderHarness()
        defer { h.cleanUp() }
        let notice = CallMicrophoneNotice.noCallMicrophone(deviceName: "Built-in Microphone")
        h.input.noticeOnNextStart(notice)
        let folder = try h.recorder.start(h.request(microphone: .automatic))
        h.push(seconds: 1, channel: .far)
        h.push(seconds: 1, channel: .near)
        h.recorder.checkInputs()
        #expect(h.input.starts == 1)
        #expect(h.recorder.status().microphoneNotice == notice)
        #expect(try h.record(at: folder).nearDevice == "Test Microphone")
    }
}
