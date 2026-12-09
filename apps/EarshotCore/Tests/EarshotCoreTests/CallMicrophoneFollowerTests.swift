import Foundation
import Testing
import EarshotCore

struct CallMicrophoneFollowerTests {
    typealias F = FollowFixtures

    @Test func automaticNoneAtStartSwitchesWhenAppStarts() {
        var f = F.follower(startNotice: F.noneFound)
        #expect(f.observe(F.nothingInUse, nearSilent: false) == .none)
        #expect(f.pending == nil)
        let action = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false)
        #expect(action == .switchTo(F.usb, .appeared))
        #expect(f.pending == F.usb)
    }

    @Test func automaticNoneAtStartUsesStep24nOrder() {
        // Two devices in use; the one whose app also plays audio wins.
        let snap = AudioActivitySnapshot(
            processes: [F.process(pid: 201, output: false, uid: "usb-1"),
                        F.process(pid: 202, output: true, uid: "usb-2")],
            devices: F.all, defaultUID: "test-mic", ownPID: F.ownPID)
        var f = F.follower(startNotice: F.noneFound)
        #expect(f.observe(snap, nearSilent: false) == .switchTo(F.desk, .appeared))
    }

    @Test func automaticNoneAtStartIgnoresCurrentDevice() {
        var f = F.follower(startNotice: F.noneFound)
        #expect(f.observe(F.snapshot(using: ["test-mic"]), nearSilent: false) == .none)
        #expect(f.pending == nil)
        // A call app that later moves to another microphone is followed.
        #expect(f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false) == .switchTo(F.usb, .appeared))
    }

    @Test func ownProcessIgnored() {
        var f = F.follower(startNotice: F.noneFound)
        let snap = AudioActivitySnapshot(processes: [F.process(pid: F.ownPID, uid: "usb-1")],
                                         devices: F.all, defaultUID: "test-mic", ownPID: F.ownPID)
        #expect(f.observe(snap, nearSilent: false) == .none)
        #expect(snap.otherProcessCount == 0)
    }

    @Test func automaticSilentSwitchesToOtherInUse() {
        var f = F.follower()
        let action = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: true)
        #expect(action == .switchTo(F.usb, .silent))
        #expect(f.lookedWhileSilent)
    }

    @Test func automaticSilentNoOtherStays() {
        var f = F.follower()
        #expect(f.observe(F.nothingInUse, nearSilent: true) == .none)
        #expect(f.observe(F.snapshot(using: ["test-mic"]), nearSilent: true) == .none)
        #expect(f.lookedWhileSilent)
        #expect(f.pending == nil)
    }

    @Test func automaticWithSoundAndMicFoundAtStartDoesNothing() {
        var f = F.follower()
        #expect(f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false) == .none)
        #expect(!f.lookedWhileSilent)
    }

    @Test func explicitNeverSwitchesOnItsOwn() {
        for choice in [MicrophoneChoice.systemDefault, .device(uid: "test-mic", name: "Test Microphone")] {
            var f = F.follower(choice, startNotice: F.noneFound)
            #expect(f.policy == .explicit)
            for silent in [false, true] {
                #expect(f.observe(F.snapshot(using: ["usb-1"]), nearSilent: silent) == .none)
                #expect(f.pending == nil)
                #expect(!f.hasSwitched)
            }
        }
    }

    @Test func explicitOfferFollowsSilence() {
        var f = F.follower(.systemDefault)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: true)
        #expect(f.offer == F.usb)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false)
        #expect(f.offer == nil)
        _ = f.observe(F.nothingInUse, nearSilent: true)
        #expect(f.offer == nil)
        _ = f.observe(F.snapshot(using: ["test-mic"]), nearSilent: true)
        #expect(f.offer == nil)
    }

    @Test func explicitOfferAccepted() {
        var f = F.follower(.device(uid: "test-mic", name: "Test Microphone"))
        #expect(f.acceptOffer() == .none)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: true)
        #expect(f.acceptOffer() == .switchTo(F.usb, .offered))
        #expect(f.pending == F.usb)
        f.switchFinished(succeeded: true)
        #expect(f.hasSwitched)
        #expect(f.currentUID == "usb-1")
        #expect(f.currentName == "USB Camera")
        #expect(f.offer == nil)
        #expect(f.pending == nil)
    }

    @Test func settledAfterSwitch() {
        var f = F.follower(startNotice: F.noneFound)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false)
        f.switchFinished(succeeded: true)
        // The old device is now the one an app uses, and the near channel is silent.
        #expect(f.observe(F.snapshot(using: ["test-mic"]), nearSilent: true) == .none)
        #expect(!f.needsLook(nearSilent: true))
        #expect(f.acceptOffer() == .none)
        #expect(f.pending == nil)
    }

    @Test func failedSwitchRefusesDevice() {
        var f = F.follower(startNotice: F.noneFound)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false)
        f.switchFinished(succeeded: false)
        #expect(!f.hasSwitched)
        #expect(f.currentUID == "test-mic")
        #expect(f.refusedUIDs == ["usb-1"])
        #expect(f.pending == nil)
        // Never tried again; another device still can be.
        #expect(f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false) == .none)
        #expect(f.observe(F.snapshot(using: ["usb-1", "usb-2"]), nearSilent: false) == .switchTo(F.desk, .appeared))
    }

    @Test func failedOfferIsNotOfferedAgain() {
        var f = F.follower(.systemDefault)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: true)
        _ = f.acceptOffer()
        f.switchFinished(succeeded: false)
        #expect(f.offer == nil)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: true)
        #expect(f.offer == nil)
    }

    @Test func nothingHappensWhilePending() {
        var f = F.follower(startNotice: F.noneFound)
        _ = f.observe(F.snapshot(using: ["usb-1"]), nearSilent: false)
        #expect(!f.needsLook(nearSilent: true))
        #expect(f.observe(F.snapshot(using: ["usb-2"]), nearSilent: true) == .none)
        #expect(f.pending == F.usb)
    }

    @Test func needsLookOnlyWhenARuleCanAct() {
        // Automatic that found a microphone: only while silent.
        let found = F.follower()
        #expect(!found.needsLook(nearSilent: false))
        #expect(found.needsLook(nearSilent: true))
        // Automatic, Start found none: always, until a switch.
        let none = F.follower(startNotice: F.noneFound)
        #expect(none.needsLook(nearSilent: false))
        // Several in use is not "none".
        let several = F.follower(startNotice: .severalInUse(deviceName: "USB Camera"))
        #expect(!several.needsLook(nearSilent: false))
        // Explicit: only while silent, whatever the Start notice.
        let explicit = F.follower(.systemDefault, startNotice: F.noneFound)
        #expect(!explicit.needsLook(nearSilent: false))
        #expect(explicit.needsLook(nearSilent: true))
    }

    @Test func policyFromChoice() {
        #expect(F.follower(.automatic).policy == .automatic)
        #expect(F.follower(.systemDefault).policy == .explicit)
        #expect(F.follower(.device(uid: "x", name: "X")).policy == .explicit)
    }

    @Test func snapshotTypesAreNotDescribable() {
        func isDescribable(_ value: Any) -> Bool {
            value is CustomStringConvertible || value is CustomDebugStringConvertible || value is Encodable
        }
        #expect(!isDescribable(AudioActivitySnapshot.empty))
        #expect(!isDescribable(F.follower()))
        #expect(!isDescribable(MicrophoneFollowAction.none))
    }

    @Test func snapshotBasics() {
        #expect(AudioActivitySnapshot.empty.otherProcessCount == 0)
        #expect(F.snapshot(using: ["usb-1", "usb-2"]).otherProcessCount == 2)
        #expect(MicrophoneFollowRule.allCases.map(\.rawValue) == ["appeared", "silent", "offered"])
    }
}
