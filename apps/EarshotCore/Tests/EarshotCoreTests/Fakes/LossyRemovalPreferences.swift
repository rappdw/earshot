import Foundation
import EarshotCore

/// A legacy store whose removals can be dropped, standing in for a kill before
/// UserDefaults persisted them. The first `keepRemovals` removals happen; later
/// ones are dropped. `onRemove` runs before each removal, dropped or not.
final class LossyRemovalPreferences: PreferenceStore {
    private(set) var values: [String: Any]
    private var remaining: Int
    var onRemove: ((String) -> Void)?

    init(values: [String: Any], keepRemovals: Int) {
        self.values = values
        self.remaining = keepRemovals
    }

    func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
    func data(forKey defaultName: String) -> Data? { values[defaultName] as? Data }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }

    func removeObject(forKey defaultName: String) {
        onRemove?(defaultName)
        guard values[defaultName] != nil else { return }
        if remaining > 0 {
            remaining -= 1
            values[defaultName] = nil
        }
    }
}
