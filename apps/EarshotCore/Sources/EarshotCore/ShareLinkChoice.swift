import Foundation

/// Constants the extension and its tests share (DESIGN 4.18). The choice itself is
/// ShareReceived, which takes what LinkAddress.check accepts. The type names are those of the activation rule in
/// EarshotShare-Info.plist.
public enum ShareLinkChoice {
    public static let urlType = "public.url"
    public static let fileURLType = "public.file-url"
}

/// What happened to one attachment.
public enum ShareLoad: Sendable, Equatable {
    /// canLoadObject(URL) was false, or a link was already taken.
    case notTried
    /// Tried; the load gave nothing (or an error).
    case noURL
    /// Tried; URL.absoluteString. Held in memory only, never in the report.
    case url(String)
}

/// The reason code of the web link check, for the report.
public enum ShareCheck: String, Sendable, CaseIterable {
    case notTried = "not tried"
    case noValue = "no value"
    case empty = "empty"
    case tooLong = "too long"
    case notHTTP = "not http"
    case spaceInside = "space inside"
    case noHost = "no host"
    case accepted = "accepted"

    public static func of(_ load: ShareLoad) -> ShareCheck {
        switch load {
        case .notTried: return .notTried
        case .noURL: return .noValue
        case .url(let text):
            switch LinkAddress.check(text) {
            case .success: return .accepted
            case .failure(.empty): return .empty
            case .failure(.tooLong): return .tooLong
            case .failure(.notHTTP): return .notHTTP
            case .failure(.notALink):
                let inner = text.unicodeScalars.drop(while: { InitialPrompt.isPythonWhitespace($0) })
                    .reversed().drop(while: { InitialPrompt.isPythonWhitespace($0) })
                return inner.contains { LinkTitle.isUnwantedInLink($0) } ? .spaceInside : .noHost
            }
        }
    }
}

public struct ShareReceivedAttachment: Sendable, Equatable {
    /// 0-based index of its extension item.
    public let item: Int
    public let types: [String]
    public let load: ShareLoad

    public init(item: Int, types: [String], load: ShareLoad) {
        self.item = item
        self.types = types
        self.load = load
    }
}

/// What the extension received and which link it took (DESIGN 4.18, step 24z). The app layer
/// records each attachment in the order the host hands them over and loads only while
/// `wantsLoad`. The report holds type identifiers and URL schemes only.
public struct ShareReceived: Sendable, Equatable {
    public static let reportLimit = 2000
    private static let maxLines = 6
    private static let maxTypes = 5
    private static let maxIdentifier = 40
    private static let schemes: Set<String> = ["http", "https", "file", "mailto", "tel", "sms", "ftp", "data", "about"]

    public private(set) var itemCount: Int
    public private(set) var attachments: [ShareReceivedAttachment] = []
    /// The first recorded url whose text LinkAddress.check accepts, as loaded (untrimmed).
    /// Set once, never replaced.
    public private(set) var link: String?

    public init(itemCount: Int) {
        self.itemCount = itemCount
    }

    /// True while no link has been taken.
    public var wantsLoad: Bool { link == nil }

    public mutating func record(item: Int, types: [String], load: ShareLoad) {
        attachments.append(ShareReceivedAttachment(item: item, types: types, load: load))
        if link == nil, case .url(let text) = load, ShareCheck.of(load) == .accepted {
            link = text
        }
    }

    /// "none", one of http https file mailto tel sms ftp data about, or "other".
    public static func schemeLabel(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars.drop(while: { InitialPrompt.isPythonWhitespace($0) }))
        guard let colon = scalars.firstIndex(of: ":"), colon > 0 else { return "none" }
        let part = scalars[..<colon]
        func isLetter(_ s: Unicode.Scalar) -> Bool {
            (s.value >= 0x41 && s.value <= 0x5A) || (s.value >= 0x61 && s.value <= 0x7A)
        }
        guard isLetter(part[part.startIndex]) else { return "none" }
        for s in part where !(isLetter(s) || (s.value >= 0x30 && s.value <= 0x39) || s == "+" || s == "-" || s == ".") {
            return "none"
        }
        var lowered = ""
        for s in part {
            lowered.unicodeScalars.append((s.value >= 0x41 && s.value <= 0x5A) ? Unicode.Scalar(s.value + 32)! : s)
        }
        return schemes.contains(lowered) ? lowered : "other"
    }

    private static func clean(_ identifier: String) -> String {
        var cleaned = String.UnicodeScalarView()
        var count = 0
        for s in identifier.unicodeScalars {
            let v = s.value
            let ok = (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39)
                || s == "." || s == "-" || s == "_"
            count += 1
            if count <= maxIdentifier { cleaned.append(ok ? s : "?") }
        }
        if count > maxIdentifier {
            return String(String.UnicodeScalarView(cleaned.prefix(maxIdentifier - 3))) + "..."
        }
        return String(cleaned)
    }

    private static func plural(_ n: Int, _ word: String) -> String {
        "\(n) \(word)\(n == 1 ? "" : "s")"
    }

    /// The report: counts, then up to six attachments with their type identifiers and what the
    /// load gave (never the link). Lines joined with a newline, no trailing newline.
    public var report: String {
        var lines = ["Received \(Self.plural(itemCount, "item")), \(Self.plural(attachments.count, "attachment"))."]
        var perItem: [Int: Int] = [:]
        for attachment in attachments.prefix(Self.maxLines) {
            let position = (perItem[attachment.item] ?? 0) + 1
            perItem[attachment.item] = position
            var types = attachment.types.prefix(Self.maxTypes).map(Self.clean).joined(separator: ", ")
            if attachment.types.isEmpty { types = "(no types)" }
            if attachment.types.count > Self.maxTypes {
                types += ", +\(attachment.types.count - Self.maxTypes) more"
            }
            let load: String
            switch attachment.load {
            case .notTried: load = ShareCheck.notTried.rawValue
            case .noURL: load = ShareCheck.noValue.rawValue
            case .url(let text):
                load = "URL \(Self.schemeLabel(text)), \(ShareCheck.of(attachment.load).rawValue)"
            }
            lines.append("\(attachment.item + 1).\(position) \(types): \(load)")
        }
        if attachments.count > Self.maxLines {
            let more = attachments.count - Self.maxLines
            lines.append("+\(more) more \(more == 1 ? "attachment" : "attachments").")
        }
        return String(lines.joined(separator: "\n").prefix(Self.reportLimit))
    }
}
