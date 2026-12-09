import Foundation
import Testing
import EarshotCore

struct MacRecorderSharedWatchTests {
    typealias F = FollowFixtures
    typealias E = CallEndFixtures
    private let n = 480_000

    private func feed(_ h: MacRecorderHarness, _ channel: MeetingChannel, value: Int16, frames: Int) {
        var left = frames
        while left > 0 {
            let count = min(left, 1_600)
            h.recorder.append([Int16](repeating: value, count: count), channel: channel)
            left -= count
        }
    }

    private func started(microphone: MicrophoneChoice, notice: CallMicrophoneNotice? = nil) throws
        -> MacRecorderHarness {
        let h = try MacRecorderHarness()
        h.input.noticeOnNextStart(notice)
        _ = try h.recorder.start(h.request(microphone: microphone))
        return h
    }

    @Test func watchCallSwitchesAsFollowDoes() throws {
        let h = try started(microphone: .automatic, notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.nothingInUse, F.nothingInUse, F.snapshot(using: ["usb-1"])])
        h.recorder.watchCall()
        h.recorder.watchCall()
        #expect(h.input.switchTargets.isEmpty)
        h.recorder.watchCall()
        #expect(h.input.activityReads == 3)
        #expect(h.input.switchTargets == ["usb-1"])
        #expect(h.logs.entries.contains { $0.message == "call microphone switched, rule appeared" })
    }

    @Test func watchCallReadsForCallEndWhereFollowWouldNot() throws {
        let h = try started(microphone: .systemDefault)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .near, value: 1_000, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 0)
        h.recorder.watchCall()
        #expect(h.input.activityReads == 1)
        #expect(h.recorder.status().microphoneOffer == nil)
        #expect(h.recorder.takeSilenceNotification() == nil)
        #expect(h.input.switchTargets.isEmpty)
        // The next look reads again (the call end watch); nothing 24w does changes.
        h.recorder.watchCall()
        #expect(h.input.activityReads == 2)
        #expect(h.recorder.status().microphoneOffer == nil)
        #expect(h.recorder.takeSilenceNotification() == nil)
    }

    @Test func followCallMicrophoneDoesNotWatchCallEnd() throws {
        let h = try started(microphone: .automatic, notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([E.holding([200])])
        h.recorder.followCallMicrophone()
        h.input.scriptActivity([E.quiet])
        for _ in 0..<10 {
            h.clock.advance(by: 2)
            h.recorder.followCallMicrophone()
        }
        #expect(h.input.activityReads == 11)
        #expect(h.recorder.status().callEndQuestion == nil)
    }

    @Test func countLineOnceWithBothEntryPoints() throws {
        let h = try started(microphone: .automatic, notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([E.quiet])
        h.recorder.watchCall()
        h.recorder.followCallMicrophone()
        h.recorder.watchCall()
        h.recorder.followCallMicrophone()
        let count = h.logs.entries.filter { $0.message.hasPrefix("call audio look") }.count
        #expect(count == 1)
    }
}
