import Foundation
import EarshotCore

/// Devices and snapshots for the call-microphone follow tests. Names and uids
/// are invented.
enum FollowFixtures {
    static let builtin = AudioDeviceInfo(objectID: 1, uid: "test-mic", name: "Test Microphone", inputStreamCount: 1)
    static let usb = AudioDeviceInfo(objectID: 2, uid: "usb-1", name: "USB Camera", inputStreamCount: 1)
    static let desk = AudioDeviceInfo(objectID: 3, uid: "usb-2", name: "Desk Mic", inputStreamCount: 1)
    static let all = [builtin, usb, desk]
    static let ownPID: Int32 = 100

    static func process(pid: Int32 = 200, input: Bool = true, output: Bool = false,
                        uid: String) -> AudioProcessInputUse {
        AudioProcessInputUse(pid: pid, isRunningInput: input, isRunningOutput: output,
                             inputDevices: [ReportedAudioDevice(uid: uid)])
    }

    /// Another app uses each of `uids` for input; none plays audio unless `output`.
    static func snapshot(using uids: [String], output: Bool = false,
                         defaultUID: String? = "test-mic") -> AudioActivitySnapshot {
        let processes = uids.enumerated().map { process(pid: 200 + Int32($0.offset), output: output, uid: $0.element) }
        return AudioActivitySnapshot(processes: processes, devices: all, defaultUID: defaultUID, ownPID: ownPID)
    }

    static let nothingInUse = AudioActivitySnapshot(processes: [], devices: all, defaultUID: "test-mic",
                                                    ownPID: ownPID)

    static func follower(_ choice: MicrophoneChoice = .automatic, startNotice: CallMicrophoneNotice? = nil,
                         current: AudioDeviceInfo = builtin) -> CallMicrophoneFollower {
        CallMicrophoneFollower(choice: choice, startNotice: startNotice, currentUID: current.uid,
                               currentName: current.name)
    }

    static let noneFound = CallMicrophoneNotice.noCallMicrophone(deviceName: "Test Microphone")
}
