import Foundation

/// The microphone a Mac recording uses: the system's default input read at
/// each Start, or one chosen device.
public enum MicrophoneChoice: Sendable, Equatable {
    case systemDefault
    case device(uid: String, name: String)

    private struct Stored: Codable {
        var name: String
        var uid: String
    }

    /// Absent, unparseable, or a uid that is empty gives .systemDefault.
    public static func load(from preferences: any PreferenceStore) -> MicrophoneChoice {
        guard let data = preferences.data(forKey: PreferenceKey.microphone),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              !stored.uid.isEmpty else { return .systemDefault }
        return .device(uid: stored.uid, name: stored.name)
    }

    /// .systemDefault removes the key; .device writes the JSON object, keys sorted.
    public func save(to preferences: any PreferenceStore) {
        switch self {
        case .systemDefault:
            preferences.removeObject(forKey: PreferenceKey.microphone)
        case .device(let uid, let name):
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(Stored(name: name, uid: uid)) {
                preferences.set(data, forKey: PreferenceKey.microphone)
            }
        }
    }

    /// .systemDefault: the default input when it is pickable, else .noMicrophone.
    /// .device: InputDeviceChoice.resolve; notConnected becomes .microphoneNotConnected(name:).
    public func resolve(in devices: [AudioDeviceInfo],
                        defaultUID: String?) throws(MacRecordingStartError) -> AudioDeviceInfo {
        switch self {
        case .systemDefault:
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

    /// One line for the menu: "System default (USB Camera)", "USB Camera",
    /// "USB Camera (not connected)", "System default (none)".
    public static func summary(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?) -> String {
        let pickable = InputDeviceChoice.pickable(devices)
        switch choice {
        case .systemDefault:
            return "System default (\(defaultInput(pickable, defaultUID)?.name ?? "none"))"
        case .device(let uid, let name):
            if let found = pickable.first(where: { $0.uid == uid }) { return found.name }
            return "\(name) (not connected)"
        }
    }
}

public struct MicrophoneEntry: Sendable, Equatable, Identifiable {
    public static let systemDefaultID = ""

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
