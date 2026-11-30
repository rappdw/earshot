import Foundation

/// One Core Audio device, as plain values the app reads from the HAL.
public struct AudioDeviceInfo: Sendable, Equatable, Identifiable {
    /// AudioObjectID. Only valid while the device is connected.
    public let objectID: UInt32
    /// kAudioDevicePropertyDeviceUID. Stable across reconnects.
    public let uid: String
    /// kAudioObjectPropertyName.
    public let name: String
    /// Input streams (kAudioDevicePropertyStreams, input scope).
    public let inputStreamCount: Int
    public var id: String { uid }

    public init(objectID: UInt32, uid: String, name: String, inputStreamCount: Int) {
        self.objectID = objectID
        self.uid = uid
        self.name = name
        self.inputStreamCount = inputStreamCount
    }
}

/// One row of the input picker.
public struct InputDeviceEntry: Sendable, Equatable, Identifiable {
    public let uid: String
    /// "USB Camera", "USB Camera (system default)" or "AirPods (not connected)".
    public let label: String
    public let isConnected: Bool
    public var id: String { uid }

    public init(uid: String, label: String, isConnected: Bool) {
        self.uid = uid
        self.label = label
        self.isConnected = isConnected
    }
}

public enum InputSelectionError: Error, Equatable, CustomStringConvertible {
    case noneSelected
    case notConnected(name: String)

    public var description: String {
        switch self {
        case .noneSelected:
            return "Choose an input device, then press Start."
        case .notConnected(let name):
            return "The input \"\(name)\" is not connected. Connect it or choose another input, then press Start. Nothing was recorded."
        }
    }
}

public enum InputDeviceChoice {
    /// The UID prefix of earshot's own capture aggregate. Never listed.
    public static let ownAggregateUIDPrefix = "earshot-capture-"

    /// Devices with input streams, without earshot's own aggregate, first
    /// occurrence of each uid, sorted by lowercased name then uid.
    public static func pickable(_ devices: [AudioDeviceInfo]) -> [AudioDeviceInfo] {
        var seen = Set<String>()
        var out: [AudioDeviceInfo] = []
        for device in devices where device.inputStreamCount > 0 && !device.uid.hasPrefix(ownAggregateUIDPrefix) {
            if seen.insert(device.uid).inserted { out.append(device) }
        }
        return out.sorted { a, b in
            let an = a.name.lowercased(), bn = b.name.lowercased()
            return an != bn ? an < bn : a.uid < b.uid
        }
    }

    /// The default when it is pickable, else the first pickable device, else nil.
    public static func initialSelection(pickable: [AudioDeviceInfo], defaultUID: String?) -> String? {
        if let defaultUID, pickable.contains(where: { $0.uid == defaultUID }) { return defaultUID }
        return pickable.first?.uid
    }

    /// A non-nil selection is kept even when it is no longer pickable.
    public static func reconcile(current: String?, pickable: [AudioDeviceInfo], defaultUID: String?) -> String? {
        if let current { return current }
        return initialSelection(pickable: pickable, defaultUID: defaultUID)
    }

    /// One entry per pickable device, plus a "not connected" entry at the end
    /// when the selection is not pickable.
    public static func entries(pickable: [AudioDeviceInfo], selection: String?, defaultUID: String?,
                               lastKnownName: String?) -> [InputDeviceEntry] {
        var out = pickable.map { device in
            InputDeviceEntry(uid: device.uid,
                             label: device.uid == defaultUID ? "\(device.name) (system default)" : device.name,
                             isConnected: true)
        }
        if let selection, !pickable.contains(where: { $0.uid == selection }) {
            out.append(InputDeviceEntry(uid: selection,
                                        label: "\(lastKnownName ?? "Unknown device") (not connected)",
                                        isConnected: false))
        }
        return out
    }

    /// The Start check, against a device list read just now.
    public static func resolve(uid: String?, name: String?,
                               in devices: [AudioDeviceInfo]) throws(InputSelectionError) -> AudioDeviceInfo {
        guard let uid else { throw .noneSelected }
        guard let found = pickable(devices).first(where: { $0.uid == uid }) else {
            throw .notConnected(name: name ?? "the chosen input")
        }
        return found
    }
}

/// The devices a recording actually used, for the report.
public struct CaptureDevices: Sendable, Equatable {
    /// Input device name.
    public var input: String
    /// Default output name at Start, or "none".
    public var output: String
    /// Combined only: the name of the device that clocks the aggregate.
    public var clock: String?

    public init(input: String, output: String, clock: String?) {
        self.input = input
        self.output = output
        self.clock = clock
    }

    /// Name for the aggregate's main sub-device UID. Never returns the UID.
    public static func clockName(mainSubDeviceUID: String?, devices: [AudioDeviceInfo]) -> String {
        guard let mainSubDeviceUID else { return "not reported" }
        if !mainSubDeviceUID.hasPrefix(InputDeviceChoice.ownAggregateUIDPrefix),
           let device = devices.first(where: { $0.uid == mainSubDeviceUID }) {
            return device.name
        }
        return "a device not in the device list"
    }

    /// Report header lines: near or room input, output, and the aggregate clock
    /// for Combined calls.
    public func lines(mode: CaptureMode, clocking: CaptureClocking) -> [CaptureSpikeReport.Line] {
        typealias Line = CaptureSpikeReport.Line
        switch mode {
        case .inPerson:
            return [Line(key: "room input", value: input), Line(key: "output", value: output)]
        case .call:
            var out = [Line(key: "near input", value: input), Line(key: "output", value: output)]
            if clocking == .combined { out.append(Line(key: "aggregate clock", value: clock ?? "not reported")) }
            return out
        }
    }
}
