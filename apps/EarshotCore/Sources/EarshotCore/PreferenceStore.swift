import Foundation

/// The app's preferences. UserDefaults conforms as it is. Not Sendable: use
/// it on the main actor. A conformer that is read off the main actor must be
/// thread-safe (UserDefaults and FilePreferenceStore are).
public protocol PreferenceStore: AnyObject {
    func string(forKey defaultName: String) -> String?
    func data(forKey defaultName: String) -> Data?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: PreferenceStore {}

/// Reads of what setup and settings stored. None of these holds the token.
public enum StoredConfiguration {
    /// PreferenceKey.serverURL text; nil when absent.
    public static func serverURLText(in p: any PreferenceStore) -> String? {
        p.string(forKey: PreferenceKey.serverURL)
    }

    /// EarmarkEndpoint(string:) of that text; nil when absent or it no longer parses.
    public static func endpoint(in p: any PreferenceStore) -> EarmarkEndpoint? {
        guard let text = serverURLText(in: p) else { return nil }
        return EarmarkEndpoint(string: text)
    }

    public static func settings(in p: any PreferenceStore) -> EarshotSettings {
        EarshotSettings.decode(p.data(forKey: PreferenceKey.settings))
    }

    public static func meetingsFolderBookmark(in p: any PreferenceStore) -> Data? {
        p.data(forKey: PreferenceKey.meetingsFolderBookmark)
    }

    /// The chosen microphone (Mac); the system default when nothing is stored.
    public static func microphone(in p: any PreferenceStore) -> MicrophoneChoice {
        MicrophoneChoice.load(from: p)
    }
}
