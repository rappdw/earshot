import Foundation

/// What the extension needs besides the token (DESIGN 4.5): earmark's URL and the options
/// Add Link would send. Kept in a Keychain item, never in a file.
public struct ShareSetup: Sendable, Equatable {
    public static let schema = 1
    public let endpoint: EarmarkEndpoint
    /// InitialPrompt.trim(settings.glossary).text and WhisperLanguage.normalize(settings.language),
    /// exactly as LinkEntry.new computes them.
    public let options: LinkOptions

    /// nil when settings.language is not a Whisper language.
    public init?(endpoint: EarmarkEndpoint, settings: EarshotSettings) {
        let language: String?
        do { language = try WhisperLanguage.normalize(settings.language) } catch { return nil }
        self.endpoint = endpoint
        options = LinkOptions(initialPrompt: InitialPrompt.trim(settings.glossary).text, language: language)
    }

    private init(endpoint: EarmarkEndpoint, options: LinkOptions) {
        self.endpoint = endpoint
        self.options = options
    }

    /// {"initial_prompt":<string|null>,"language":<string|null>,"schema":1,"server":"<endpoint.description>"},
    /// keys sorted, compact, "/" not escaped. An empty prompt is written as null.
    public func encoded() -> Data {
        var prompt: Any = NSNull()
        if let text = options.initialPrompt, !text.isEmpty { prompt = text }
        let object: [String: Any] = [
            "initial_prompt": prompt,
            "language": options.language.map { $0 as Any } ?? NSNull(),
            "schema": Self.schema,
            "server": endpoint.description,
        ]
        let data = try? JSONSerialization.data(withJSONObject: object,
                                               options: [.sortedKeys, .withoutEscapingSlashes])
        return data ?? Data()
    }

    /// nil for: nil data, not a JSON object, schema not 1, server missing or not
    /// EarmarkEndpoint(string:), initial_prompt or language neither string nor null,
    /// a language WhisperLanguage.normalize refuses.
    public static func decode(_ data: Data?) -> ShareSetup? {
        guard let data,
              let parsed = try? JSONSerialization.jsonObject(with: data),
              let object = parsed as? [String: Any],
              let schema = object["schema"] as? Int, schema == Self.schema,
              let server = object["server"] as? String,
              let endpoint = EarmarkEndpoint(string: server) else { return nil }
        var prompt: String?
        switch object["initial_prompt"] {
        case nil, is NSNull: break
        case let text as String: prompt = text.isEmpty ? nil : text
        default: return nil
        }
        var language: String?
        switch object["language"] {
        case nil, is NSNull: break
        case let text as String:
            do { language = try WhisperLanguage.normalize(text) } catch { return nil }
        default: return nil
        }
        return ShareSetup(endpoint: endpoint, options: LinkOptions(initialPrompt: prompt, language: language))
    }
}

public enum ShareSetupAction: Sendable, Equatable { case leave, write(Data), remove }

extension ShareSetup {
    /// ready nil (still loading) -> leave. ready false -> remove when stored != nil, else leave.
    /// ready true: endpoint nil or ShareSetup(endpoint:settings:) nil -> remove when stored != nil,
    /// else leave; encoded() == stored -> leave; else write(encoded()).
    public static func action(ready: Bool?, endpoint: EarmarkEndpoint?, settings: EarshotSettings,
                              stored: Data?) -> ShareSetupAction {
        guard let ready else { return .leave }
        let removal: ShareSetupAction = stored != nil ? .remove : .leave
        guard ready else { return removal }
        guard let endpoint, let setup = ShareSetup(endpoint: endpoint, settings: settings) else { return removal }
        let data = setup.encoded()
        return data == stored ? .leave : .write(data)
    }
}
