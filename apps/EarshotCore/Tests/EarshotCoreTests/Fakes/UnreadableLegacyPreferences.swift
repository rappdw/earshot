import Foundation
import EarshotCore

/// A legacy store that answers nil for everything, as UserDefaults does in a
/// background relaunch before the first unlock since a reboot. Records removals.
final class UnreadableLegacyPreferences: PreferenceStore {
    private(set) var removals: [String] = []

    func string(forKey defaultName: String) -> String? { nil }
    func data(forKey defaultName: String) -> Data? { nil }
    func set(_ value: Any?, forKey defaultName: String) {}
    func removeObject(forKey defaultName: String) { removals.append(defaultName) }
}
