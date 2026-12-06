import Foundation

/// The microphone a Mac recording uses: Automatic, the system's default input
/// read at each Start, or one chosen device.
public enum MicrophoneChoice: Sendable, Equatable {
    /// Call mode: the input another process is using at Start (step 24n).
    /// In person: the system default input. The default when nothing is stored.
    case automatic
    case systemDefault
    case device(uid: String, name: String)

    private struct Stored: Codable {
        var name: String
        var uid: String
    }

    private struct SystemDefaultMarker: Codable {
        var choice: String
    }

    /// Absent (neither a Data nor a String value) gives .automatic. A JSON
    /// object with a non-empty uid gives .device. Any other value gives
    /// .systemDefault.
    public static func load(from preferences: any PreferenceStore) -> MicrophoneChoice {
        guard let data = preferences.data(forKey: PreferenceKey.microphone) else {
            return preferences.string(forKey: PreferenceKey.microphone) == nil ? .automatic : .systemDefault
        }
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data),
              !stored.uid.isEmpty else { return .systemDefault }
        return .device(uid: stored.uid, name: stored.name)
    }

    /// .automatic removes the key; .systemDefault writes {"choice":"system-default"};
    /// .device writes the JSON object. Keys are sorted.
    public func save(to preferences: any PreferenceStore) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        switch self {
        case .automatic:
            preferences.removeObject(forKey: PreferenceKey.microphone)
        case .systemDefault:
            if let data = try? encoder.encode(SystemDefaultMarker(choice: "system-default")) {
                preferences.set(data, forKey: PreferenceKey.microphone)
            }
        case .device(let uid, let name):
            if let data = try? encoder.encode(Stored(name: name, uid: uid)) {
                preferences.set(data, forKey: PreferenceKey.microphone)
            }
        }
    }

    /// .automatic and .systemDefault: the default input when it is pickable, else .noMicrophone.
    /// .device: InputDeviceChoice.resolve; notConnected becomes .microphoneNotConnected(name:).
    public func resolve(in devices: [AudioDeviceInfo],
                        defaultUID: String?) throws(MacRecordingStartError) -> AudioDeviceInfo {
        switch self {
        case .automatic, .systemDefault:
            let pickable = InputDeviceChoice.pickable(devices)
            guard let defaultUID, let found = pickable.first(where: { $0.uid == defaultUID }) else {
                throw .noMicrophone
            }
            return found
        case .device(let uid, let name):
            do throws(InputSelectionError) {
                return try InputDeviceChoice.resolve(uid: uid, name: name, in: devices)
            } catch {
                switch error {
                case .noneSelected: throw .noMicrophone
                case .notConnected(let missing): throw .microphoneNotConnected(name: missing)
                }
            }
        }
    }

    /// The Start resolution. `inputUses` is called at most once, and only when
    /// self is .automatic and mode is .call.
    public func resolveAtStart(mode: CaptureMode, devices: [AudioDeviceInfo], defaultUID: String?,
                               ownPID: Int32,
                               inputUses: () -> [AudioProcessInputUse])
        throws(MacRecordingStartError) -> MicrophoneResolution {
        guard case .automatic = self, mode == .call else {
            return MicrophoneResolution(device: try resolve(in: devices, defaultUID: defaultUID), notice: nil)
        }
        let found = CallMicrophone.inUse(inputUses(), devices: devices, defaultUID: defaultUID, ownPID: ownPID)
        switch found.count {
        case 0:
            let fallback = try resolve(in: devices, defaultUID: defaultUID)
            return MicrophoneResolution(device: fallback, notice: .noCallMicrophone(deviceName: fallback.name))
        case 1:
            return MicrophoneResolution(device: found[0], notice: nil)
        default:
            return MicrophoneResolution(device: found[0], notice: .severalInUse(deviceName: found[0].name))
        }
    }

    private static func defaultInput(_ pickable: [AudioDeviceInfo], _ defaultUID: String?) -> AudioDeviceInfo? {
        guard let defaultUID else { return nil }
        return pickable.first { $0.uid == defaultUID }
    }

    /// The picker rows: system default first, then each pickable device, then
    /// the chosen device when it is not connected.
    public static func entries(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?) -> [MicrophoneEntry] {
        let pickable = InputDeviceChoice.pickable(devices)
        let defaultName = defaultInput(pickable, defaultUID)?.name ?? "none"
        var out = [MicrophoneEntry(id: MicrophoneEntry.systemDefaultID, label: "System default (\(defaultName))",
                                   choice: .systemDefault, isConnected: true)]
        for device in pickable {
            out.append(MicrophoneEntry(id: device.uid, label: device.name,
                                       choice: .device(uid: device.uid, name: device.name), isConnected: true))
        }
        if case .device(let uid, let name) = choice, !pickable.contains(where: { $0.uid == uid }) {
            out.append(MicrophoneEntry(id: uid, label: "\(name) (not connected)", choice: choice, isConnected: false))
        }
        return out
    }

    /// The Settings picker: the Automatic row, then `entries` without any row
    /// whose id equals MicrophoneEntry.automaticID.
    public static func settingsEntries(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                                       defaultUID: String?) -> [MicrophoneEntry] {
        let automatic = MicrophoneEntry(id: MicrophoneEntry.automaticID, label: MicrophoneEntry.automaticLabel,
                                        choice: .automatic, isConnected: true)
        return [automatic] + entries(devices: devices, choice: choice, defaultUID: defaultUID)
            .filter { $0.id != MicrophoneEntry.automaticID }
    }

    /// One line for the menu: "System default (USB Camera)", "USB Camera",
    /// "USB Camera (not connected)", "System default (none)". Automatic in a
    /// call reads "Automatic (the call's microphone)"; in person it reads as
    /// the system default.
    public static func summary(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?, mode: CaptureMode = .call) -> String {
        let pickable = InputDeviceChoice.pickable(devices)
        switch choice {
        case .automatic where mode == .call:
            return MicrophoneEntry.automaticLabel
        case .automatic, .systemDefault:
            return "System default (\(defaultInput(pickable, defaultUID)?.name ?? "none"))"
        case .device(let uid, let name):
            if let found = pickable.first(where: { $0.uid == uid }) { return found.name }
            return "\(name) (not connected)"
        }
    }
}

public struct MicrophoneEntry: Sendable, Equatable, Identifiable {
    public static let systemDefaultID = ""
    public static let automaticID = "earshot-automatic"
    public static let automaticLabel = "Automatic (the call's microphone)"

    /// systemDefaultID, or the device uid.
    public let id: String
    public let label: String
    public let choice: MicrophoneChoice
    public let isConnected: Bool

    public init(id: String, label: String, choice: MicrophoneChoice, isConnected: Bool) {
        self.id = id
        self.label = label
        self.choice = choice
        self.isConnected = isConnected
    }
}
