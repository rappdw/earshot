import Foundation

/// Why a typed earmark address is refused.
public enum ServerAddressProblem: Error, Sendable, Equatable, CaseIterable {
    case empty              // blank after trimming whitespace and newlines
    case malformed          // URLComponents cannot parse it, or the endpoint refuses it for another reason
    case notHTTPS           // no scheme, or a scheme other than https (any case)
    case noHost             // no host, or an empty one
    case hasCredentials     // a user or a password
    case hasQueryOrFragment // a query or fragment, an empty "?" or "#" included

    /// One plain sentence for the setup screen. No input text in it.
    public var message: String {
        switch self {
        case .empty: return "Enter earmark's address."
        case .malformed: return "This is not a web address."
        case .notHTTPS: return "The address must start with https://."
        case .noHost: return "The address needs a server name after https://."
        case .hasCredentials:
            return "Leave the user name and password out of the address. The token goes in its own field."
        case .hasQueryOrFragment: return "Leave anything after ? or # out of the address."
        }
    }
}

public enum ServerAddress {
    /// Trims whitespace and newlines, then checks in this order: empty,
    /// malformed (URLComponents nil), notHTTPS, noHost, hasCredentials,
    /// hasQueryOrFragment. If none applies, returns EarmarkEndpoint(string:)
    /// or, when that is nil, .malformed.
    public static func parse(_ text: String) -> Result<EarmarkEndpoint, ServerAddressProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.empty) }
        guard let components = URLComponents(string: trimmed) else { return .failure(.malformed) }
        if components.scheme?.lowercased() != "https" { return .failure(.notHTTPS) }
        if components.host?.isEmpty ?? true { return .failure(.noHost) }
        if components.user != nil || components.password != nil { return .failure(.hasCredentials) }
        if components.percentEncodedQuery != nil || components.percentEncodedFragment != nil
            || trimmed.contains("?") || trimmed.contains("#") {
            return .failure(.hasQueryOrFragment)
        }
        guard let endpoint = EarmarkEndpoint(string: trimmed) else { return .failure(.malformed) }
        return .success(endpoint)
    }
}
