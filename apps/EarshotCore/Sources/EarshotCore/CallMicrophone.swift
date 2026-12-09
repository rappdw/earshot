import Foundation

/// One device a process reports in input scope (kAudioProcessPropertyDevices).
public struct ReportedAudioDevice: Sendable, Equatable {
    /// kAudioDevicePropertyDeviceUID of the reported device.
    public var uid: String
    /// UIDs of kAudioAggregateDevicePropertyActiveSubDeviceList, in order;
    /// [] when the device is not an aggregate or the list cannot be read.
    public var subDeviceUIDs: [String]

    public init(uid: String, subDeviceUIDs: [String] = []) {
        self.uid = uid
        self.subDeviceUIDs = subDeviceUIDs
    }
}

/// What one Core Audio process object says about its input, read at Start.
/// Held in memory for the choice only; never stored, logged or shown.
public struct AudioProcessInputUse: Sendable, Equatable {
    public var pid: Int32
    public var isRunningInput: Bool
    public var isRunningOutput: Bool
    public var inputDevices: [ReportedAudioDevice]

    public init(pid: Int32, isRunningInput: Bool, isRunningOutput: Bool,
                inputDevices: [ReportedAudioDevice]) {
        self.pid = pid
        self.isRunningInput = isRunningInput
        self.isRunningOutput = isRunningOutput
        self.inputDevices = inputDevices
    }
}

/// The one line the recording screen shows about an Automatic choice.
public enum CallMicrophoneNotice: Sendable, Equatable {
    case noCallMicrophone(deviceName: String)
    case severalInUse(deviceName: String)
    /// After Start (step 24w): the recording moved to the call's microphone.
    case moved(deviceName: String)
    /// After Start (step 24w): the switch failed; the old microphone still records.
    case couldNotSwitch(deviceName: String, keptName: String)

    public var message: String {
        switch self {
        case .noCallMicrophone(let name):
            return "No call microphone found; recording \(name)."
        case .severalInUse(let name):
            return "More than one microphone is in use; recording \(name)."
        case .moved(let name):
            return "The recording moved to \(name), the microphone the call is using."
        case .couldNotSwitch(let name, let kept):
            return "\(AppName.display) could not switch to \(name); still recording \(kept)."
        }
    }
}

/// The microphone a Start resolved to, and the line to show, if any.
public struct MicrophoneResolution: Sendable, Equatable {
    public var device: AudioDeviceInfo
    public var notice: CallMicrophoneNotice?

    public init(device: AudioDeviceInfo, notice: CallMicrophoneNotice?) {
        self.device = device
        self.notice = notice
    }
}

public enum CallMicrophone {
    /// The pickable input devices that other processes are using for input,
    /// once each, best first: devices used by a process that also plays audio,
    /// then devices that are not the system default input, then name order.
    /// [] when none.
    public static func inUse(_ uses: [AudioProcessInputUse], devices: [AudioDeviceInfo],
                             defaultUID: String?, ownPID: Int32) -> [AudioDeviceInfo] {
        let pickable = InputDeviceChoice.pickable(devices)
        func device(_ uid: String) -> AudioDeviceInfo? { pickable.first { $0.uid == uid } }

        var order: [String] = []
        var withOutput: [String: Bool] = [:]
        for use in uses where use.pid != ownPID && use.isRunningInput {
            for reported in use.inputDevices {
                let found: AudioDeviceInfo?
                if let direct = device(reported.uid) {
                    found = direct
                } else {
                    let subs = reported.subDeviceUIDs.compactMap(device)
                    found = subs.first { $0.outputStreamCount == 0 } ?? subs.first
                }
                guard let found else { continue }
                if withOutput[found.uid] == nil { order.append(found.uid) }
                withOutput[found.uid] = (withOutput[found.uid] ?? false) || use.isRunningOutput
            }
        }
        let found = order.compactMap(device)
        return found.sorted { a, b in
            let ao = withOutput[a.uid] ?? false, bo = withOutput[b.uid] ?? false
            if ao != bo { return ao }
            let ad = a.uid == defaultUID, bd = b.uid == defaultUID
            if ad != bd { return !ad }
            let an = a.name.lowercased(), bn = b.name.lowercased()
            if an != bn { return an < bn }
            return a.uid < b.uid
        }
    }
}
