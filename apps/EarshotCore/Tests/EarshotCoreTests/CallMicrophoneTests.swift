import Foundation
import Testing
import EarshotCore

struct CallMicrophoneTests {
    private let ownPID: Int32 = 100

    private func dev(_ uid: String, _ name: String, inputs: Int = 1, outputs: Int = 0) -> AudioDeviceInfo {
        AudioDeviceInfo(objectID: 1, uid: uid, name: name, inputStreamCount: inputs, outputStreamCount: outputs)
    }

    private func use(pid: Int32, in isIn: Bool = true, out: Bool = false,
                     _ devices: [ReportedAudioDevice]) -> AudioProcessInputUse {
        AudioProcessInputUse(pid: pid, isRunningInput: isIn, isRunningOutput: out, inputDevices: devices)
    }

    private func rep(_ uid: String, subs: [String] = []) -> ReportedAudioDevice {
        ReportedAudioDevice(uid: uid, subDeviceUIDs: subs)
    }

    private var builtin: AudioDeviceInfo { dev("builtin", "Built-in Microphone") }
    private var usb: AudioDeviceInfo { dev("usb-1", "USB Camera") }

    private func resolve(_ choice: MicrophoneChoice = .automatic, mode: CaptureMode = .call,
                         devices: [AudioDeviceInfo]? = nil, defaultUID: String? = "builtin",
                         uses: [AudioProcessInputUse]) throws -> MicrophoneResolution {
        try choice.resolveAtStart(mode: mode, devices: devices ?? [builtin, usb], defaultUID: defaultUID,
                                  ownPID: ownPID, inputUses: { uses })
    }

    @Test func otherProcessOnWebcamIsChosen() throws {
        var calls = 0
        let result = try MicrophoneChoice.automatic.resolveAtStart(
            mode: .call, devices: [builtin, usb], defaultUID: "builtin", ownPID: ownPID,
            inputUses: { calls += 1; return [use(pid: 200, out: true, [rep("usb-1")])] })
        #expect(result.device.uid == "usb-1")
        #expect(result.notice == nil)
        #expect(calls == 1)
    }

    @Test func ownProcessDoesNotCount() throws {
        let result = try resolve(uses: [use(pid: 100, [rep("usb-1")])])
        #expect(result.device.uid == "builtin")
        #expect(result.notice == .noCallMicrophone(deviceName: "Built-in Microphone"))
    }

    @Test func processNotRunningInputDoesNotCount() throws {
        let result = try resolve(uses: [use(pid: 200, in: false, out: true, [rep("usb-1")])])
        #expect(result.device.uid == "builtin")
        #expect(result.notice == .noCallMicrophone(deviceName: "Built-in Microphone"))
    }

    @Test func outputOnlyDeviceIsIgnored() throws {
        let speakers = dev("speakers", "Speakers", inputs: 0, outputs: 2)
        let result = try resolve(devices: [builtin, usb, speakers], uses: [use(pid: 200, [rep("speakers")])])
        #expect(result.device.uid == "builtin")
        #expect(result.notice != nil)
    }

    @Test func earshotAggregateIsIgnored() throws {
        let own = dev("earshot-capture-x", "earshot capture", inputs: 2)
        let result = try resolve(devices: [builtin, own], uses: [use(pid: 200, [rep("earshot-capture-x")])])
        #expect(result.device.uid == "builtin")
        #expect(result.notice != nil)
    }

    @Test func privateAggregateStandsForItsMicrophone() throws {
        let speakers = dev("speakers", "Speakers", inputs: 0, outputs: 2)
        let result = try resolve(devices: [builtin, usb, speakers],
                                 uses: [use(pid: 200, [rep("vpau-1", subs: ["speakers", "usb-1"])])])
        #expect(result.device.uid == "usb-1")
        #expect(result.notice == nil)
    }

    @Test func aggregateSubDevicePrefersPureInput() throws {
        let airpods = dev("airpods", "AirPods", inputs: 1, outputs: 2)
        let both = try resolve(devices: [builtin, usb, airpods],
                               uses: [use(pid: 200, [rep("vpau-1", subs: ["airpods", "usb-1"])])])
        #expect(both.device.uid == "usb-1")
        let only = try resolve(devices: [builtin, usb, airpods],
                               uses: [use(pid: 200, [rep("vpau-1", subs: ["airpods"])])])
        #expect(only.device.uid == "airpods")
    }

    @Test func visibleAggregateIsUsedAsItself() throws {
        let aggregate = dev("agg-1", "Aggregate", inputs: 2, outputs: 2)
        let result = try resolve(devices: [builtin, usb, aggregate],
                                 uses: [use(pid: 200, [rep("agg-1", subs: ["usb-1"])])])
        #expect(result.device.uid == "agg-1")
    }

    @Test func unreadableAggregateFallsBack() throws {
        let result = try resolve(uses: [use(pid: 200, [rep("vpau-1")])])
        #expect(result.device.uid == "builtin")
        #expect(result.notice == .noCallMicrophone(deviceName: "Built-in Microphone"))
    }

    @Test func noneInUseFallsBackWithNotice() throws {
        let result = try resolve(uses: [])
        #expect(result.device.uid == "builtin")
        #expect(result.notice == .noCallMicrophone(deviceName: "Built-in Microphone"))
    }

    @Test func noneInUseAndNoDefaultIsNoMicrophone() {
        #expect(throws: MacRecordingStartError.noMicrophone) {
            try resolve(defaultUID: nil, uses: [])
        }
    }

    @Test func sameDeviceTwiceIsOneInput() throws {
        let result = try resolve(uses: [use(pid: 200, [rep("usb-1")]), use(pid: 300, out: true, [rep("usb-1")])])
        #expect(result.device.uid == "usb-1")
        #expect(result.notice == nil)
    }

    @Test func playingProcessWinsOverListener() throws {
        let mic2 = dev("mic-2", "Another Mic")
        let result = try resolve(devices: [builtin, usb, mic2],
                                 uses: [use(pid: 200, [rep("mic-2")]), use(pid: 300, out: true, [rep("builtin")])])
        #expect(result.device.uid == "builtin")
        #expect(result.notice == .severalInUse(deviceName: "Built-in Microphone"))
    }

    @Test func nonDefaultWinsAmongEquals() throws {
        let result = try resolve(uses: [use(pid: 200, out: true, [rep("builtin")]),
                                        use(pid: 300, out: true, [rep("usb-1")])])
        #expect(result.device.uid == "usb-1")
        #expect(result.notice == .severalInUse(deviceName: "USB Camera"))
    }

    @Test func nameOrderBreaksTies() throws {
        let zeta = dev("z", "Zeta"), alpha = dev("a", "alpha")
        let result = try resolve(devices: [builtin, zeta, alpha],
                                 uses: [use(pid: 200, [rep("z")]), use(pid: 300, [rep("a")])])
        #expect(result.device.uid == "a")
    }

    @Test func inPersonAutomaticIsSystemDefault() throws {
        var called = false
        let result = try MicrophoneChoice.automatic.resolveAtStart(
            mode: .inPerson, devices: [builtin, usb], defaultUID: "builtin", ownPID: ownPID,
            inputUses: { called = true; return [use(pid: 200, [rep("usb-1")])] })
        #expect(!called)
        #expect(result.device.uid == "builtin")
        #expect(result.notice == nil)
    }

    @Test func systemDefaultAndDeviceIgnoreProcesses() throws {
        var called = false
        let a = try MicrophoneChoice.systemDefault.resolveAtStart(
            mode: .call, devices: [builtin, usb], defaultUID: "builtin", ownPID: ownPID,
            inputUses: { called = true; return [] })
        #expect(a.device.uid == "builtin")
        let b = try MicrophoneChoice.device(uid: "usb-1", name: "USB Camera").resolveAtStart(
            mode: .call, devices: [builtin, usb], defaultUID: "builtin", ownPID: ownPID,
            inputUses: { called = true; return [] })
        #expect(b.device.uid == "usb-1")
        #expect(b.notice == nil)
        #expect(throws: MacRecordingStartError.microphoneNotConnected(name: "USB Camera")) {
            try MicrophoneChoice.device(uid: "usb-1", name: "USB Camera").resolveAtStart(
                mode: .call, devices: [builtin], defaultUID: "builtin", ownPID: ownPID,
                inputUses: { called = true; return [] })
        }
        #expect(!called)
    }

    @Test func noticeMessages() {
        #expect(CallMicrophoneNotice.noCallMicrophone(deviceName: "X").message
                == "No call microphone found; recording X.")
        #expect(CallMicrophoneNotice.severalInUse(deviceName: "X").message
                == "More than one microphone is in use; recording X.")
    }

    @Test func inUseRanksAll() {
        let mic2 = dev("mic-2", "Another Mic")
        let ranked = CallMicrophone.inUse(
            [use(pid: 200, [rep("mic-2")]), use(pid: 300, out: true, [rep("builtin")]), use(pid: 400, [rep("usb-1")])],
            devices: [builtin, usb, mic2], defaultUID: "builtin", ownPID: ownPID)
        #expect(ranked.map(\.uid) == ["builtin", "mic-2", "usb-1"])
    }

    @Test func severalInUseNotice() throws {
        let result = try resolve(uses: [use(pid: 200, [rep("builtin")]), use(pid: 300, [rep("usb-1")])])
        #expect(result.notice == .severalInUse(deviceName: "USB Camera"))
        #expect(result.notice?.message == "More than one microphone is in use; recording USB Camera.")
    }

    @Test func movedAndCouldNotSwitchMessages() {
        #expect(CallMicrophoneNotice.moved(deviceName: "USB Camera").message
                == "The recording moved to USB Camera, the microphone the call is using.")
        #expect(CallMicrophoneNotice.couldNotSwitch(deviceName: "USB Camera", keptName: "Built-in Microphone").message
                == "SoundMargin could not switch to USB Camera; still recording Built-in Microphone.")
    }
}
