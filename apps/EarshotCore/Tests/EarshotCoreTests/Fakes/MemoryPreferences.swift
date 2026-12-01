import Foundation
import EarshotCore

/// An in-memory PreferenceStore.
final class MemoryPreferences: PreferenceStore {
    private(set) var values: [String: Any] = [:]

    init() {}

    func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
    func data(forKey defaultName: String) -> Data? { values[defaultName] as? Data }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    func removeObject(forKey defaultName: String) { values[defaultName] = nil }

    /// Every stored value as UTF-8 text, for searching.
    var allText: [String] {
        values.values.map { value in
            if let text = value as? String { return text }
            if let data = value as? Data { return String(decoding: data, as: UTF8.self) }
            return "\(value)"
        }
    }
}
