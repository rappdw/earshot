import Foundation

/// Why a setup link is refused. No link text in any message.
public enum SetupLinkProblem: Error, Sendable, Equatable {
    case tooLong            // absoluteString over 2048 UTF-8 bytes
    case notSetupLink       // components nil; scheme not earshot; host not setup;
                            // user, password, port, non-empty path or fragment present
    case missingAddress     // no query items, or the url item's value is nil or ""
    case extraFields        // more than one item, or an item not named exactly "url"
    case unsafeCharacters   // the value holds a scalar outside 0x21...0x7E
    case address(ServerAddressProblem)   // ServerAddress.parse refused the value
    case alreadySetUp       // a valid link outside the first-run setup screen

    static let invalidText = "This setup link is not valid."

    public var message: String {
        switch self {
        case .tooLong, .notSetupLink, .missingAddress, .extraFields, .unsafeCharacters:
            return Self.invalidText + " Ask the operator for a new one, or type the address."
        case .address(let problem):
            return Self.invalidText + " " + problem.message
        case .alreadySetUp:
            return "\(AppName.display) is already set up. To use another earmark address, open Settings and change it there."
        }
    }

    public var kind: SetupLinkProblemKind {
        switch self {
        case .tooLong: return .tooLong
        case .notSetupLink: return .notSetupLink
        case .missingAddress: return .missingAddress
        case .extraFields: return .extraFields
        case .unsafeCharacters: return .unsafeCharacters
        case .address: return .address
        case .alreadySetUp: return .alreadySetUp
        }
    }
}

/// For log lines (AppLogger accepts String-backed CaseIterable enums).
public enum SetupLinkProblemKind: String, Sendable, CaseIterable {
    case tooLong, notSetupLink, missingAddress, extraFields, unsafeCharacters, address, alreadySetUp
}

public enum SetupLinkDisposition: Sendable, Equatable {
    case fill(EarmarkEndpoint)       // put endpoint.description in the address field
    case wait                        // route is .loading: hold the URL, decide after launch
    case refuse(SetupLinkProblem)
}

/// `earshot://setup?url=<percent-encoded https URL>`. The link carries the
/// address only, never a token, and it can only fill the address field on the
/// first-run setup screen.
public enum SetupLink {
    public static let scheme = "earshot"
    public static let host = "setup"
    public static let addressField = "url"
    public static let maxLength = 2048

    /// The scheme only, case-insensitively. Says where a URL goes, not whether it is valid.
    public static func isSetupLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme
    }

    /// The checks, in order: length, URL shape, scheme, host, no user, password
    /// or port, empty path, no fragment, exactly one item named "url", a value
    /// of printable ASCII only, then ServerAddress.
    public static func parse(_ url: URL) -> Result<EarmarkEndpoint, SetupLinkProblem> {
        if url.absoluteString.utf8.count > maxLength { return .failure(.tooLong) }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.notSetupLink)
        }
        if components.scheme?.lowercased() != scheme { return .failure(.notSetupLink) }
        if components.host?.lowercased() != host { return .failure(.notSetupLink) }
        if components.user != nil || components.password != nil || components.port != nil {
            return .failure(.notSetupLink)
        }
        if components.percentEncodedPath != "" { return .failure(.notSetupLink) }
        if components.percentEncodedFragment != nil { return .failure(.notSetupLink) }
        guard let items = components.queryItems, !items.isEmpty else { return .failure(.missingAddress) }
        if items.count != 1 || items[0].name != addressField { return .failure(.extraFields) }
        guard let value = items[0].value, !value.isEmpty else { return .failure(.missingAddress) }
        if value.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value > 0x7E }) {
            return .failure(.unsafeCharacters)
        }
        switch ServerAddress.parse(value) {
        case .failure(let problem): return .failure(.address(problem))
        case .success(let endpoint): return .success(endpoint)
        }
    }

    /// "earshot://setup?url=" + endpoint.description percent-encoded with only
    /// ASCII letters, digits and "-._~" left as they are (what Python's
    /// urllib.parse.quote(s, safe="") produces).
    public static func link(for endpoint: EarmarkEndpoint) -> URL {
        let hex = Array("0123456789ABCDEF")
        var encoded = ""
        for byte in endpoint.description.utf8 {
            let isPlain = (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A) || byte == 0x2D || byte == 0x2E
                || byte == 0x5F || byte == 0x7E
            if isPlain {
                encoded.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                encoded.append("%")
                encoded.append(hex[Int(byte >> 4)])
                encoded.append(hex[Int(byte & 0x0F)])
            }
        }
        // The text is plain ASCII by construction, so this cannot fail.
        return URL(string: "\(scheme)://\(host)?\(addressField)=\(encoded)")
            ?? URL(fileURLWithPath: "/")
    }

    /// parse first; a refusal is .refuse. Then: .loading -> .wait;
    /// .setup(.firstRun, _) -> .fill; any other route -> .refuse(.alreadySetUp).
    public static func disposition(for url: URL, route: AppRoute) -> SetupLinkDisposition {
        let endpoint: EarmarkEndpoint
        switch parse(url) {
        case .failure(let problem): return .refuse(problem)
        case .success(let parsed): endpoint = parsed
        }
        switch route {
        case .loading: return .wait
        case .setup(.firstRun, _): return .fill(endpoint)
        case .setup, .chooseMeetingsFolder, .ready: return .refuse(.alreadySetUp)
        }
    }
}
