import Foundation

/// The earmark base URL: https, a host, an optional port and path prefix.
public struct EarmarkEndpoint: Sendable, Equatable, CustomStringConvertible {
    /// Normalised: scheme "https", host, port if given, path prefix with
    /// trailing slashes removed ("" for none). No user, password, query, fragment.
    public let baseURL: URL
    private let host: String
    private let port: Int?
    private let prefix: String

    public init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else { return nil }
        self.init(components: components, text: trimmed)
    }

    public init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        self.init(components: components, text: url.absoluteString)
    }

    private init?(components: URLComponents, text: String) {
        guard components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.percentEncodedQuery == nil, components.percentEncodedFragment == nil
        else { return nil }
        // An empty "?" or "#" counts as present.
        if text.contains("?") || text.contains("#") { return nil }
        var prefix = components.percentEncodedPath
        while prefix.hasSuffix("/") { prefix.removeLast() }
        var normal = URLComponents()
        normal.scheme = "https"
        normal.host = host
        normal.port = components.port
        normal.percentEncodedPath = prefix
        guard let url = normal.url else { return nil }
        self.baseURL = url
        self.host = host
        self.port = components.port
        self.prefix = prefix
    }

    public var description: String { baseURL.absoluteString }

    /// prefix + path, with query items; `path` starts with "/" ("/v1/..." or "/healthz").
    func url(path: String, query: [URLQueryItem] = []) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.port = port
        c.percentEncodedPath = prefix + path
        if !query.isEmpty { c.queryItems = query }
        return c.url ?? baseURL
    }
}

/// The bearer token. Never printed: description, debugDescription and dump
/// all show "EarmarkToken(redacted)".
public struct EarmarkToken: Sendable, Equatable, CustomStringConvertible,
                            CustomDebugStringConvertible, CustomReflectable {
    let value: String

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value <= 0x7E })
        else { return nil }
        self.value = trimmed
    }

    /// For writing to the Keychain (step 11) only.
    public func withSecret<R>(_ body: (String) throws -> R) rethrows -> R {
        try body(value)
    }

    public var description: String { "EarmarkToken(redacted)" }
    public var debugDescription: String { "EarmarkToken(redacted)" }
    public var customMirror: Mirror { Mirror(self, children: []) }
}
