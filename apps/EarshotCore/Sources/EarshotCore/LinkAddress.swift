import Foundation

/// Why a typed or pasted link is not sent. Messages are fixed text.
public enum LinkInputProblem: String, Error, Sendable, CaseIterable {
    case empty, tooLong, notHTTP, notALink

    public var message: String {
        switch self {
        case .empty: return "Paste or type a link."
        case .tooLong: return "That link is too long. earmark takes links of up to 2048 characters."
        case .notHTTP: return "\(AppName.display) sends links that start with https:// or http://."
        case .notALink: return "That is not a whole link. Copy the link again and paste it here."
        }
    }
}

/// A link that passed the app's rule (DESIGN 4.17). `text` is what is sent.
public struct LinkAddress: Sendable, Hashable {
    public static let maxCharacters = 2048

    /// The input with surrounding Python whitespace removed; otherwise verbatim.
    public let text: String
    /// The host, ASCII letters lowercased, without user, password or port.
    public let host: String

    private init(text: String, host: String) {
        self.text = text
        self.host = host
    }

    /// The rule of DESIGN 4.17, a plain scan of the scalars. Nothing is parsed
    /// with URLComponents and nothing in the text is changed.
    public static func check(_ raw: String) -> Result<LinkAddress, LinkInputProblem> {
        var scalars = Array(raw.unicodeScalars)
        while let last = scalars.last, InitialPrompt.isPythonWhitespace(last) { scalars.removeLast() }
        var start = 0
        while start < scalars.count, InitialPrompt.isPythonWhitespace(scalars[start]) { start += 1 }
        scalars.removeFirst(start)

        if scalars.isEmpty { return .failure(.empty) }
        if scalars.count > maxCharacters { return .failure(.tooLong) }

        func lowered(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
            (0x41...0x5A).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x20) ?? scalar : scalar
        }
        func hasPrefix(_ prefix: String) -> Bool {
            let p = Array(prefix.unicodeScalars)
            return scalars.count >= p.count && zip(scalars, p).allSatisfy { lowered($0) == $1 }
        }
        let schemeLength: Int
        if hasPrefix("https://") {
            schemeLength = 8
        } else if hasPrefix("http://") {
            schemeLength = 7
        } else {
            return .failure(.notHTTP)
        }

        for scalar in scalars where LinkTitle.isUnwantedInLink(scalar) { return .failure(.notALink) }

        var end = scalars.count
        for (index, scalar) in scalars.enumerated() where index >= schemeLength {
            if scalar == "/" || scalar == "?" || scalar == "#" { end = index; break }
        }
        let authority = scalars[schemeLength..<end]
        let hostPart: ArraySlice<Unicode.Scalar>
        if let at = authority.lastIndex(of: "@") {
            hostPart = authority[(at + 1)...]
        } else {
            hostPart = authority
        }
        var host: ArraySlice<Unicode.Scalar>
        if hostPart.first == "[" {
            guard let close = hostPart.firstIndex(of: "]") else { return .failure(.notALink) }
            host = hostPart[hostPart.startIndex...close]
        } else if let colon = hostPart.lastIndex(of: ":"),
                  hostPart[(colon + 1)...].allSatisfy({ (0x30...0x39).contains($0.value) }) {
            host = hostPart[..<colon]
        } else {
            host = hostPart
        }
        if host.isEmpty { return .failure(.notALink) }

        var hostText = String.UnicodeScalarView()
        for scalar in host { hostText.append(lowered(scalar)) }
        var textView = String.UnicodeScalarView()
        textView.append(contentsOf: scalars)
        return .success(LinkAddress(text: String(textView), host: String(hostText)))
    }
}

/// A link job's title as earmark sends it: untrusted third-party text. It is
/// cleaned to one line of plain text and shown with Text(verbatim:).
public enum LinkTitle {
    public static let maxScalars = 200

    /// Scalars that are never kept: controls, line and paragraph separators and
    /// the bidirectional controls U+061C, U+200E, U+200F, U+202A to U+202E and
    /// U+2066 to U+2069.
    static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return true
        default: break
        }
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// What may not appear inside a link: whitespace and everything isDropped.
    static func isUnwantedInLink(_ scalar: Unicode.Scalar) -> Bool {
        InitialPrompt.isPythonWhitespace(scalar) || isDropped(scalar)
    }

    /// nil when nothing is left. Python whitespace becomes one space, dropped
    /// scalars vanish, runs of spaces become one, the result is stripped, cut to
    /// 200 scalars and stripped again.
    public static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var kept: [Unicode.Scalar] = []
        for scalar in raw.unicodeScalars {
            if InitialPrompt.isPythonWhitespace(scalar) {
                if kept.last != " " { kept.append(" ") }
            } else if !isDropped(scalar) {
                kept.append(scalar)
            }
        }
        func stripped(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
            var out = scalars[...]
            while out.first == " " { out = out.dropFirst() }
            while out.last == " " { out = out.dropLast() }
            return Array(out)
        }
        var result = stripped(kept)
        if result.count > maxScalars { result = stripped(Array(result.prefix(maxScalars))) }
        if result.isEmpty { return nil }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: result)
        return String(view)
    }

    /// clean(raw) ?? link.host
    public static func title(_ raw: String?, link: LinkAddress) -> String {
        clean(raw) ?? link.host
    }
}
