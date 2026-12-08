import Foundation

public enum SettingsProblem: Error, Sendable, Equatable {
    case unknownLanguage(String)          // the text as given
    case retentionDaysOutOfRange(Int)

    /// A fixed sentence. The language text is not echoed.
    public var message: String {
        switch self {
        case .unknownLanguage:
            return "Choose a language from the list, or leave it empty to detect it."
        case .retentionDaysOutOfRange:
            return "Keep audio for 0 to 3650 days. 0 keeps it forever."
        }
    }
}

public struct EarshotSettings: Sendable, Equatable, Codable {
    public static let defaultRetentionDays = 14
    public static let retentionDaysRange: ClosedRange<Int> = 0...3650
    public static let defaultContext: MeetingContext? = .business

    /// "" means the near channel is labelled YOU.
    public var userName: String
    /// Raw; InitialPrompt.trim cuts it when sent.
    public var glossary: String
    /// A lowercase section 11 code; nil means detect.
    public var language: String?
    /// nil means the meetings folder itself (no context).
    public var defaultContext: MeetingContext?
    /// 0 means never delete.
    public var audioRetentionDays: Int

    public init(userName: String = "", glossary: String = "", language: String? = nil,
                defaultContext: MeetingContext? = EarshotSettings.defaultContext,
                audioRetentionDays: Int = EarshotSettings.defaultRetentionDays) {
        self.userName = userName
        self.glossary = glossary
        self.language = language
        self.defaultContext = defaultContext
        self.audioRetentionDays = audioRetentionDays
    }

    /// userName stripped of Python whitespace, glossary unchanged, language
    /// through WhisperLanguage.normalize, days checked against the range.
    /// Language is checked before days.
    public func validated() throws -> EarshotSettings {
        let code: String?
        do {
            code = try WhisperLanguage.normalize(language)
        } catch {
            throw SettingsProblem.unknownLanguage(language ?? "")
        }
        guard Self.retentionDaysRange.contains(audioRetentionDays) else {
            throw SettingsProblem.retentionDaysOutOfRange(audioRetentionDays)
        }
        return EarshotSettings(userName: PythonText.strip(userName), glossary: glossary, language: code,
                               defaultContext: defaultContext, audioRetentionDays: audioRetentionDays)
    }

    /// JSON object, keys sorted, exactly the five keys. nil language and nil
    /// context are written as null.
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }

    /// Never throws: nil, non-JSON or a non-object gives the defaults.
    public static func decode(_ data: Data?) -> EarshotSettings {
        guard let data, let value = try? JSONDecoder().decode(EarshotSettings.self, from: data) else {
            return EarshotSettings()
        }
        return value
    }

    private enum CodingKeys: String, CodingKey {
        case userName = "user_name"
        case glossary
        case language
        case defaultContext = "default_context"
        case audioRetentionDays = "audio_retention_days"
    }

    /// Lenient per field (absent or wrong type gives the field's default).
    /// Throws only when the top level is not an object.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userName = (try? c.decode(String.self, forKey: .userName)) ?? ""
        glossary = (try? c.decode(String.self, forKey: .glossary)) ?? ""
        if let text = try? c.decode(String.self, forKey: .language),
           let code = try? WhisperLanguage.normalize(text) {
            language = code
        } else {
            language = nil
        }
        if !c.contains(.defaultContext) {
            defaultContext = Self.defaultContext
        } else if (try? c.decodeNil(forKey: .defaultContext)) == true {
            defaultContext = nil
        } else if let text = try? c.decode(String.self, forKey: .defaultContext),
                  let context = MeetingContext(rawValue: text) {
            defaultContext = context
        } else {
            defaultContext = Self.defaultContext
        }
        if let days = try? c.decode(Int.self, forKey: .audioRetentionDays) {
            audioRetentionDays = min(max(days, Self.retentionDaysRange.lowerBound), Self.retentionDaysRange.upperBound)
        } else {
            audioRetentionDays = Self.defaultRetentionDays
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userName, forKey: .userName)
        try c.encode(glossary, forKey: .glossary)
        try c.encode(language, forKey: .language)
        try c.encode(defaultContext, forKey: .defaultContext)
        try c.encode(audioRetentionDays, forKey: .audioRetentionDays)
    }
}

/// The preference keys the apps use. None holds the token.
public enum PreferenceKey {
    /// String: EarmarkEndpoint.description
    public static let serverURL = "earshot.server-url"
    /// Data: EarshotSettings.encoded()
    public static let settings = "earshot.settings"
    /// Data: security-scoped bookmark, Mac only
    public static let meetingsFolderBookmark = "earshot.meetings-folder-bookmark"
    /// Data: JSON {"name", "uid"} of the chosen microphone, or
    /// {"choice":"system-default"} for the system default, Mac only (steps 19
    /// and 24n). Absent means Automatic.
    /// Not in `all`: that list is the iPhone's migration list.
    public static let microphone = "earshot.microphone"
    /// Data: ContextFolderList.encoded(), the folders chosen for Business and
    /// Personal, Mac only (step 24r). Absent until the first choice. Not in `all`.
    public static let contextFolders = "earshot.context-folders"
    /// The three, in this order.
    public static let all: [String] = [serverURL, settings, meetingsFolderBookmark]
}
