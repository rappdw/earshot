import Foundation
import Testing
import EarshotCore

struct MacRecorderSilenceNotificationTests {
    typealias F = FollowFixtures
    private let n = 480_000

    private func feed(_ h: MacRecorderHarness, value: Int16, frames: Int) {
        var left = frames
        while left > 0 {
            let count = min(left, 1_600)
            h.recorder.append([Int16](repeating: value, count: count), channel: .near)
            left -= count
        }
    }

    private func started(mode: CaptureMode = .call,
                         microphone: MicrophoneChoice = .systemDefault) throws -> MacRecorderHarness {
        let h = try MacRecorderHarness()
        _ = try h.recorder.start(h.request(mode: mode, microphone: microphone))
        return h
    }

    @Test func notBeforeALook() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        #expect(h.recorder.status().silenceWarning != nil)
        #expect(h.recorder.takeSilenceNotification() == nil)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() == .silentMicrophone(deviceName: "Test Microphone"))
    }

    @Test func oncePerRecording() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() != nil)
        #expect(h.recorder.takeSilenceNotification() == nil)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() == nil)
    }

    @Test func notWhenNotSilent() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, value: 1000, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() == nil)
    }

    @Test func notWhileSwitchPending() throws {
        let h = try started(microphone: .automatic)
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        let box = NotificationBox()
        h.input.onSwitch { [recorder = h.recorder!] in box.set(recorder.takeSilenceNotification()) }
        h.input.scriptSwitch(.fail)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        #expect(box.value == nil)
        // The switch failed, so the warning still stands and is posted once.
        #expect(h.recorder.takeSilenceNotification() == .silentMicrophone(deviceName: "Test Microphone"))
    }

    @Test func automaticSwitchPostsNothing() throws {
        let h = try started(microphone: .automatic)
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        #expect(h.input.switchTargets == ["usb-1"])
        #expect(h.recorder.takeSilenceNotification() == nil)
    }

    @Test func offerNamedInBody() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        let warning = try #require(h.recorder.takeSilenceNotification())
        #expect(warning == .silentMicrophoneOtherInUse(deviceName: "Test Microphone", otherName: "USB Camera"))
        #expect(warning.notificationBody == "Test Microphone has sent no sound for 30 seconds. Another app is using USB Camera. Open SoundMargin in the menu bar to switch to it.")
    }

    @Test func resetsForNextRecording() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() != nil)
        feed(h, value: 1000, frames: 1_600)
        _ = h.recorder.stop()
        _ = try h.recorder.start(h.request(microphone: .systemDefault))
        feed(h, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() != nil)
    }

    @Test func inPersonNever() throws {
        let h = try started(mode: .inPerson)
        defer { h.cleanUp() }
        h.recorder.append([Int16](repeating: 0, count: n), channel: .far)
        h.recorder.followCallMicrophone()
        #expect(h.recorder.takeSilenceNotification() == nil)
    }

    @Test func clearedAfterStop() throws {
        let h = try started()
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        h.recorder.followCallMicrophone()
        _ = h.recorder.stop()
        #expect(h.recorder.takeSilenceNotification() == nil)
    }

    @Test func warningRearmsAfterSwitch() throws {
        let h = try started(microphone: .automatic)
        defer { h.cleanUp() }
        feed(h, value: 0, frames: n)
        h.input.scriptActivity([F.snapshot(using: ["usb-1"])])
        h.recorder.followCallMicrophone()
        #expect(h.input.switchTargets == ["usb-1"])
        #expect(h.recorder.status().silenceWarning == nil)
        feed(h, value: 0, frames: n - 1)
        #expect(h.recorder.status().silenceWarning == nil)
        feed(h, value: 0, frames: 1)
        #expect(h.recorder.status().silenceWarning == .silentMicrophone(deviceName: "USB Camera"))
    }

    @Test func gapZerosDoNotCountAsSilenceOfTheNewMicrophone() throws {
        let h = try started(microphone: .automatic)
        defer { h.cleanUp() }
        // Just short of the warning, then a 5 s gap of zeros at the switch.
        feed(h, value: 0, frames: n - 1_000)
        #expect(h.recorder.status().silenceWarning == nil)
        h.recorder.nearSourceChanged(gapFrames: NearSwitchGap.maxGapFrames)
        // If the gap counted, the warning would show now.
        #expect(h.recorder.status().silenceWarning == nil)
        feed(h, value: 0, frames: n - 1)
        #expect(h.recorder.status().silenceWarning == nil)
        feed(h, value: 0, frames: 1)
        #expect(h.recorder.status().silenceWarning != nil)
    }

}

private final class NotificationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: MacRecordingWarning?
    func set(_ value: MacRecordingWarning?) { lock.withLock { stored = value } }
    var value: MacRecordingWarning? { lock.withLock { stored } }
}
