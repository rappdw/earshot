import Foundation
import Testing
import EarshotCore

struct MacRecorderFollowTests {
    typealias F = FollowFixtures
    private let n = 480_000

    private func feed(_ h: MacRecorderHarness, _ channel: MeetingChannel, value: Int16, frames: Int) {
        var left = frames
        while left > 0 {
            let count = min(left, 1_600)
            h.recorder.append([Int16](repeating: value, count: count), channel: channel)
            left -= count
        }
    }

    private func started(mode: CaptureMode = .call, microphone: MicrophoneChoice = .automatic,
                         notice: CallMicrophoneNotice? = nil) throws -> (MacRecorderHarness, MeetingFolder) {
        let h = try MacRecorderHarness()
        h.input.noticeOnNextStart(notice)
        let folder = try h.recorder.start(h.request(mode: mode, microphone: microphone))
        return (h, folder)
    }

    @Test func automaticNoneAtStartLooksUntilFound() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.nothingInUse, F.nothingInUse, F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        h.recorder.followCallMicrophone()
        #expect(h.input.switchTargets.isEmpty)
        #expect(h.recorder.status().microphoneNotice == F.noneFound)
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 3)
        #expect(h.input.switchTargets == ["usb-1"])
    }

    @Test func noLookAfterSwitch() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 1)
        for _ in 0..<3 { h.recorder.followCallMicrophone() }
        #expect(h.input.activityReads == 1)
        #expect(h.input.switchTargets == ["usb-1"])
        feed(h, .near, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 1)
        #expect(!h.recorder.useOfferedMicrophone())
    }

    @Test func automaticFoundAtStartSwitchesWhenSilent() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .near, value: 0, frames: n - 1)
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 0)
        feed(h, .near, value: 0, frames: 1)
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 1)
        #expect(h.input.switchTargets == ["usb-1"])
        #expect(h.logs.entries.contains { $0.message == "call microphone switched, rule silent" })
    }

    @Test func foundAtStartWithSoundNeverLooks() throws {
        let (h, _) = try started()
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .near, value: 1000, frames: 2 * n)
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 0)
        #expect(h.input.switchTargets.isEmpty)
    }

    @Test func inPersonNeverLooks() throws {
        let (h, _) = try started(mode: .inPerson)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .far, value: 0, frames: 2 * n)
        h.recorder.followCallMicrophone()
        #expect(!h.recorder.useOfferedMicrophone())
        #expect(h.recorder.takeSilenceNotification() == nil)
        #expect(h.input.activityReads == 0)
        #expect(h.input.switchTargets.isEmpty)
        #expect(h.recorder.status().microphoneOffer == nil)
    }

    @Test func noLookAfterStop() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        feed(h, .near, value: 1000, frames: 1_600)
        _ = h.recorder.stop()
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 0)
        // A new in-person recording starts clean.
        _ = try h.recorder.start(h.request(mode: .inPerson))
        h.recorder.followCallMicrophone()
        #expect(h.input.activityReads == 0)
    }

    @Test func explicitOfferInStatusAndSwitch() throws {
        let (h, _) = try started(microphone: .systemDefault)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .near, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        // Explicit: no switch on its own.
        #expect(h.input.switchTargets.isEmpty)
        let status = h.recorder.status()
        #expect(status.silenceWarning == .silentMicrophoneOtherInUse(deviceName: "Test Microphone",
                                                                      otherName: "USB Camera"))
        #expect(status.microphoneOffer == "USB Camera")
        #expect(h.recorder.useOfferedMicrophone())
        #expect(h.input.switchTargets == ["usb-1"])
        let after = h.recorder.status()
        #expect(after.microphoneNotice == .moved(deviceName: "USB Camera"))
        #expect(after.silenceWarning == nil)
        #expect(after.microphoneOffer == nil)
        // Done once: a second press does nothing.
        #expect(!h.recorder.useOfferedMicrophone())
        #expect(h.input.switchTargets == ["usb-1"])
    }

    @Test func explicitOfferGoesWhenSoundArrives() throws {
        let (h, _) = try started(microphone: .device(uid: "test-mic", name: "Test Microphone"))
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .near, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.status().microphoneOffer == "USB Camera")
        h.recorder.append([5_000], channel: .near)
        let status = h.recorder.status()
        #expect(status.microphoneOffer == nil)
        #expect(status.silenceWarning == nil)
    }

    @Test func useOfferedWithoutOfferDoesNothing() throws {
        let (h, _) = try started(microphone: .systemDefault)
        defer { h.cleanUp() }
        #expect(!h.recorder.useOfferedMicrophone())
        #expect(h.input.switchTargets.isEmpty)
    }

    @Test func failedSwitchKeepsRecording() throws {
        let (h, folder) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptSwitch(.fail)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        feed(h, .far, value: 1000, frames: 1_600)
        feed(h, .near, value: 1000, frames: 1_600)
        h.recorder.followCallMicrophone()
        let status = h.recorder.status()
        #expect(status.phase == .recording)
        #expect(status.microphoneNotice == .couldNotSwitch(deviceName: "USB Camera", keptName: "Test Microphone"))
        #expect(try h.record(at: folder).nearDevice == "Test Microphone")
        #expect(try h.record(at: folder).nearDeviceAtStart == nil)
        #expect(h.stopRequests.isEmpty)
        feed(h, .near, value: 1000, frames: 1_600)
        feed(h, .far, value: 1000, frames: 1_600)
        guard case .saved(let saved, let frames, _, _) = h.recorder.stop() else {
            Issue.record("expected a saved recording")
            return
        }
        #expect(frames == 3_200)
        #expect(AudioHeader.durationSeconds(of: saved.fileURL("near_me.wav")) == 0.2)
        #expect(h.logs.entries.contains { $0.message == "call microphone switch failed, rule appeared" })
    }

    @Test func refusedDeviceNotTriedAgain() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptSwitch(.fail)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        h.recorder.followCallMicrophone()
        #expect(h.input.switchTargets == ["usb-1"])
        // Another device can still be tried, and now works.
        h.input.scriptSwitch(.succeed(gapFrames: 0))
        h.input.scriptActivity([F.snapshot(using: ["usb-1", "usb-2"])])
        h.recorder.followCallMicrophone()
        #expect(h.input.switchTargets == ["usb-1", "usb-2"])
        #expect(h.recorder.status().microphoneNotice == .moved(deviceName: "Desk Mic"))
    }

    @Test func noticeBecomesMoved() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        #expect(h.recorder.status().microphoneNotice == .moved(deviceName: "USB Camera"))
    }

    @Test func recordUpdatedAtSwitchAndAfterStop() throws {
        let (h, folder) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        feed(h, .far, value: 1000, frames: 3 * 16_000 + 200)
        feed(h, .near, value: 1000, frames: 2 * 16_000 + 300)
        h.input.scriptSwitch(.succeed(gapFrames: 160))
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        let during = try h.record(at: folder)
        #expect(during.nearDevice == "USB Camera")
        #expect(during.nearDeviceAtStart == "Test Microphone")
        #expect(during.nearSwitchSeconds == 2)
        feed(h, .near, value: 1000, frames: 16_000)
        guard case .saved(let saved, _, _, _) = h.recorder.stop() else {
            Issue.record("expected a saved recording")
            return
        }
        let after = try h.record(at: saved)
        #expect(after.nearDevice == "USB Camera")
        #expect(after.nearDeviceAtStart == "Test Microphone")
        #expect(after.nearSwitchSeconds == 2)
        #expect(after.stopReason == "manual")
        #expect(Array(after.json.keys.suffix(2)) == ["near_device_at_start", "near_switch_sec"])
    }

    @Test func switchRecordedBeforeStopReturns() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        feed(h, .far, value: 1000, frames: 1_600)
        feed(h, .near, value: 1000, frames: 1_600)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        guard case .saved(let saved, _, _, _) = h.recorder.stop() else {
            Issue.record("expected a saved recording")
            return
        }
        #expect(try h.record(at: saved).nearDevice == "USB Camera")
    }

    @Test func inputLostAfterSwitchStopsAsNow() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        h.recorder.inputLost(.microphone)
        #expect(h.stopRequests.count == 1)
        #expect(h.stopRequests.first?.reason == .recorderExited)
        #expect(h.stopRequests.first?.notice == .microphoneStopped)
    }

    @Test func logLinesCarryNoNames() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        let before = h.logs.entries.count
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        h.recorder.followCallMicrophone()
        let lines = h.logs.entries.dropFirst(before).map(\.message)
        #expect(lines == ["call audio look, other process objects 1", "call microphone switched, rule appeared"])
        for entry in h.logs.entries {
            for secret in ["USB Camera", "usb-1", "Test Microphone", "test-mic"] {
                #expect(!entry.message.contains(secret))
            }
        }
    }

    @Test func countLoggedOncePerRecording() throws {
        let (h, _) = try started(notice: F.noneFound)
        defer { h.cleanUp() }
        h.input.scriptActivity([F.nothingInUse])
        for _ in 0..<3 { h.recorder.followCallMicrophone() }
        let looks = h.logs.entries.filter { $0.message.hasPrefix("call audio look") }
        #expect(looks.map(\.message) == ["call audio look, other process objects 0"])
    }

    @Test func followIntervalIsTwoSeconds() {
        #expect(MacRecorder.followIntervalSeconds == 2)
    }
}
