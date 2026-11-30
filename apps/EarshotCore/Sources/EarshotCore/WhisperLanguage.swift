import Foundation

public enum WhisperLanguage {
    /// The 100 codes of contract section 11.
    public static let codes: Set<String> = Set("""
        af am ar as az ba be bg bn bo br bs ca cs cy da de el en es et eu fa fi fo fr gl gu ha haw \
        he hi hr ht hu hy id is it ja jw ka kk km kn ko la lb ln lo lt lv mg mi mk ml mn mr ms mt \
        my ne nl nn no oc pa pl ps pt ro ru sa sd si sk sl sn so sq sr su sv sw ta te tg th tk tl \
        tr tt uk ur uz vi yi yo zh yue
        """.split(separator: " ").map(String.init))

    /// Trims whitespace and newlines and lowercases. nil when blank (detect).
    /// Throws `EarmarkRequestError.unknownLanguage(original)` when not a code.
    public static func normalize(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if code.isEmpty { return nil }
        guard codes.contains(code) else { throw EarmarkRequestError.unknownLanguage(raw) }
        return code
    }
}
