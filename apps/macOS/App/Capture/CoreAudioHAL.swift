import CoreAudio
import EarshotCore
import Foundation

/// A failed Core Audio call. Carries the status and the name of the call, never data.
struct HALError: Error, Equatable, CustomStringConvertible {
    let operation: String
    let status: OSStatus

    var description: String { "\(operation) failed with status \(status)" }
}

/// Thin wrappers over AudioObjectGetPropertyData and AudioObjectSetPropertyData.
enum CoreAudioHAL {
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    // MARK: Generic reads

    static func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                       initial: T, operation: String) throws -> T {
        var addr = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let status = withUnsafeMutableBytes(of: &value) { raw in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, raw.baseAddress!)
        }
        guard status == noErr else { throw HALError(operation: operation, status: status) }
        return value
    }

    static func getArray<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                            scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                            zero: T, operation: String) throws -> [T] {
        var addr = address(selector, scope: scope)
        var size: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size)
        guard sizeStatus == noErr else { throw HALError(operation: operation, status: sizeStatus) }
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        var values = [T](repeating: zero, count: count)
        var ioSize = UInt32(count * MemoryLayout<T>.stride)
        let status = values.withUnsafeMutableBytes { raw in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &ioSize, raw.baseAddress!)
        }
        guard status == noErr else { throw HALError(operation: operation, status: status) }
        return Array(values.prefix(Int(ioSize) / MemoryLayout<T>.stride))
    }

    static func getString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          operation: String) throws -> String {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr, let value else { throw HALError(operation: operation, status: status) }
        return value.takeRetainedValue() as String
    }

    // MARK: Devices

    /// nil when there is no default device or the read fails.
    static func defaultInputDevice() -> AudioObjectID? {
        defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
    }

    static func defaultOutputDevice() -> AudioObjectID? {
        defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        let id = try? get(AudioObjectID(kAudioObjectSystemObject), selector,
                          initial: AudioObjectID(kAudioObjectUnknown), operation: "default device")
        guard let id, id != AudioObjectID(kAudioObjectUnknown) else { return nil }
        return id
    }

    static func deviceUID(_ device: AudioObjectID) throws -> String {
        try getString(device, kAudioDevicePropertyDeviceUID, operation: "device UID")
    }

    static func deviceName(_ device: AudioObjectID) throws -> String {
        try getString(device, kAudioObjectPropertyName, operation: "device name")
    }

    static func nominalSampleRate(_ device: AudioObjectID) throws -> Double {
        try get(device, kAudioDevicePropertyNominalSampleRate, initial: Float64(0), operation: "sample rate")
    }

    /// The virtual format of each input stream, in stream order.
    static func inputStreamFormats(_ device: AudioObjectID) throws -> [AudioStreamBasicDescription] {
        let streams = try getArray(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput,
                                   zero: AudioStreamID(0), operation: "input streams")
        let empty = AudioStreamBasicDescription()
        return try streams.map { stream in
            try get(stream, kAudioStreamPropertyVirtualFormat, initial: empty, operation: "stream format")
        }
    }

    /// Every device in kAudioHardwarePropertyDevices, in HAL order. A device whose
    /// UID cannot be read is skipped. [] if the list cannot be read.
    static func allDevices() -> [AudioDeviceInfo] {
        let ids = (try? getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices,
                                 zero: AudioObjectID(0), operation: "device list")) ?? []
        var out: [AudioDeviceInfo] = []
        for device in ids {
            guard let uid = try? deviceUID(device) else { continue }
            let name = (try? deviceName(device)) ?? "Unknown device"
            let streams = (try? getArray(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput,
                                         zero: AudioStreamID(0), operation: "input streams")) ?? []
            let outputs = (try? getArray(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput,
                                         zero: AudioStreamID(0), operation: "output streams")) ?? []
            out.append(AudioDeviceInfo(objectID: UInt32(device), uid: uid, name: name,
                                       inputStreamCount: streams.count, outputStreamCount: outputs.count))
        }
        return out
    }

    // MARK: Processes

    /// The Core Audio process objects whose PID is this process's. Empty until
    /// the process has used the HAL.
    static func ownProcessObjects() throws -> [AudioObjectID] {
        let all = try getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList,
                               zero: AudioObjectID(0), operation: "process list")
        let me = getpid()
        return all.filter { object in
            let pid = try? get(object, kAudioProcessPropertyPID, initial: pid_t(0), operation: "process PID")
            return pid == me
        }
    }

    /// Each Core Audio process object as a plain value: PID, running input,
    /// running output, and (only when running input) the devices it reports in
    /// input scope, each with its active sub-device UIDs. A process whose PID
    /// cannot be read is skipped. A failed list read gives []. Reads no bundle
    /// ID or name, never throws and never logs.
    static func processInputUses() -> [AudioProcessInputUse] {
        let all = (try? getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList,
                                 zero: AudioObjectID(0), operation: "process list")) ?? []
        var out: [AudioProcessInputUse] = []
        for object in all {
            guard let pid = try? get(object, kAudioProcessPropertyPID, initial: pid_t(0),
                                     operation: "process PID") else { continue }
            let running = (try? get(object, kAudioProcessPropertyIsRunningInput, initial: UInt32(0),
                                    operation: "process input")) == 1
            let playing = (try? get(object, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0),
                                    operation: "process output")) == 1
            var reported: [ReportedAudioDevice] = []
            if running {
                let ids = (try? getArray(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput,
                                         zero: AudioObjectID(0), operation: "process devices")) ?? []
                for id in ids {
                    guard let uid = try? deviceUID(id) else { continue }
                    let subs = (try? getArray(id, kAudioAggregateDevicePropertyActiveSubDeviceList,
                                              zero: AudioObjectID(0), operation: "sub-devices")) ?? []
                    reported.append(ReportedAudioDevice(uid: uid, subDeviceUIDs: subs.compactMap { try? deviceUID($0) }))
                }
            }
            out.append(AudioProcessInputUse(pid: Int32(pid), isRunningInput: running, isRunningOutput: playing,
                                            inputDevices: reported))
        }
        return out
    }

    // MARK: Time

    static func hostNanosNow() -> UInt64 {
        AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())
    }
}
