import Foundation

public enum SettingsField: String, Sendable, CaseIterable {
    case userName, glossary, language, defaultContext, audioRetentionDays

    /// iPhone: all five, in this order. Mac: all but audioRetentionDays.
    public static func fields(on platform: AppPlatform) -> [SettingsField] {
        switch platform {
        case .iPhone: return allCases
        case .mac: return allCases.filter { $0 != .audioRetentionDays }
        }
    }
}

/// The settings draft and its save.
public struct SettingsEditor: Sendable, Equatable {
    /// WhisperLanguage.codes sorted ascending.
    public static let languageChoices: [String] = WhisperLanguage.codes.sorted()

    public private(set) var saved: EarshotSettings
    /// Any change clears `problem`.
    public var draft: EarshotSettings {
        didSet { if draft != oldValue { problem = nil } }
    }
    public private(set) var problem: SettingsProblem?

    public init(saved: EarshotSettings) {
        self.saved = saved
        self.draft = saved
        self.problem = nil
    }

    public var hasChanges: Bool { draft != saved }
    public var message: String? { problem?.message }

    /// Validates the draft. On failure sets `problem`, writes nothing and
    /// returns false. On success writes the validated settings under
    /// PreferenceKey.settings, takes them as saved and draft, returns true.
    public mutating func save(to preferences: any PreferenceStore) -> Bool {
        let validated: EarshotSettings
        do {
            validated = try draft.validated()
        } catch {
            problem = error as? SettingsProblem
            return false
        }
        preferences.set(validated.encoded(), forKey: PreferenceKey.settings)
        saved = validated
        draft = validated
        problem = nil
        return true
    }

    public mutating func revert() {
        draft = saved
        problem = nil
    }
}
