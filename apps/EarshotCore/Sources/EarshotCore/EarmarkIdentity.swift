import Foundation

/// GET /v1/whoami (contract section 16).
public struct EarmarkIdentity: Sendable, Equatable, Decodable {
    /// The token holder's label; untrusted, nil when absent or not a string.
    public let label: String?
    /// "api_version" as sent; nil when absent or not a string.
    public let apiVersionText: String?

    /// apiVersionText parsed; nil when absent or not a version.
    public var apiVersion: EarmarkAPIVersion? {
        apiVersionText.flatMap { EarmarkAPIVersion(parsing: $0) }
    }

    public init(label: String?, apiVersionText: String?) {
        self.label = label
        self.apiVersionText = apiVersionText
    }

    private enum CodingKeys: String, CodingKey { case label, apiVersion = "api_version" }

    /// Lenient per field: a wrong type gives nil. Only a body that is not an
    /// object fails.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try? c.decode(String.self, forKey: .label)
        apiVersionText = try? c.decode(String.self, forKey: .apiVersion)
    }
}

public struct EarmarkAPIVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    /// 0 when the text has two parts.
    public let patch: Int

    /// The first version with POST /v1/calls.
    public static let calls = EarmarkAPIVersion(major: 1, minor: 2)

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Two or three parts joined by ".", each 1...6 ASCII digits; nothing else
    /// (no spaces, signs, "v" or other digits). nil otherwise.
    public init?(parsing text: String) {
        let parts = text.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard (1...6).contains(part.count),
                  part.allSatisfy({ (0x30...0x39).contains($0.value) }),
                  let n = Int(String(String.UnicodeScalarView(part)))
            else { return nil }
            numbers.append(n)
        }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers.count == 3 ? numbers[2] : 0)
    }

    public var supportsCalls: Bool { self >= .calls }

    /// The first version with POST /v1/summaries/warm.
    public static let summaryWarm = EarmarkAPIVersion(major: 1, minor: 4)

    public var supportsSummaryWarm: Bool { self >= .summaryWarm }

    /// The first version with POST /v1/links.
    public static let links = EarmarkAPIVersion(major: 1, minor: 5)

    public var supportsLinks: Bool { self >= .links }

    public static func < (a: EarmarkAPIVersion, b: EarmarkAPIVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    /// "major.minor" when patch is 0, else "major.minor.patch".
    public var description: String {
        patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }
}

/// earmark cannot take a call: whoami was 404, or its api_version is missing,
/// not a version, or below 1.2. Nothing was uploaded.
public struct CallsUnsupportedError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The parsed version, nil when unknown. Never raw server text.
    public let serverVersion: EarmarkAPIVersion?

    public init(serverVersion: EarmarkAPIVersion?) {
        self.serverVersion = serverVersion
    }

    public var description: String {
        let tail = "Two-channel calls need version 1.2 or later. Update earmark, then try again."
        if let serverVersion {
            return "earmark at this address speaks API version \(serverVersion.description). \(tail)"
        }
        return "earmark at this address did not say which API version it speaks. \(tail)"
    }
}

/// earmark cannot take a link: whoami was 404 or unreadable, its api_version
/// is missing, not a version, or below 1.5, or POST /v1/links answered 404.
/// Nothing was sent to /v1/links.
public struct LinksUnsupportedError: Error, Sendable, Equatable, CustomStringConvertible {
    public static let message = "This earmark cannot transcribe links yet. Update earmark, then tap Retry."

    /// Parsed; nil when unknown. Never raw server text.
    public let serverVersion: EarmarkAPIVersion?

    public init(serverVersion: EarmarkAPIVersion?) {
        self.serverVersion = serverVersion
    }

    public var description: String { Self.message }
}
