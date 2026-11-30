import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum HTTPMethod: String, Sendable, Equatable {
    case get = "GET", head = "HEAD", post = "POST", delete = "DELETE"
}

/// HTTP header fields, in the order they were set. Lookup by name ignores case.
public struct HTTPHeaders: Sendable, Equatable, Sequence, ExpressibleByDictionaryLiteral,
                           CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public private(set) var fields: [(name: String, value: String)]

    public init() { fields = [] }

    /// Replaces by name (ignoring case), so a later key wins.
    public init(dictionaryLiteral elements: (String, String)...) {
        fields = []
        for (name, value) in elements { self[name] = value }
    }

    /// Keeps the fields exactly as given, duplicates included.
    public init(_ fields: [(name: String, value: String)]) { self.fields = fields }

    /// get: the value of the first field whose name matches, ignoring case.
    /// set: removes every field with that name (ignoring case); a non-nil value
    /// is then appended with the name as given.
    public subscript(name: String) -> String? {
        get {
            fields.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        set {
            fields.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            if let newValue { fields.append((name: name, value: newValue)) }
        }
    }

    public var isEmpty: Bool { fields.isEmpty }

    private static func shown(_ name: String, _ value: String) -> String {
        let lower = name.lowercased()
        return lower == "authorization" || lower == "proxy-authorization" ? "[redacted]" : value
    }

    /// `[Name: value, ...]` in field order. Authorization and
    /// Proxy-Authorization values are shown as `[redacted]`.
    public var description: String {
        "[" + fields.map { "\($0.name): \(Self.shown($0.name, $0.value))" }.joined(separator: ", ") + "]"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: fields.map { (label: Optional($0.name), value: Self.shown($0.name, $0.value) as Any) },
               displayStyle: .struct)
    }

    public func makeIterator() -> IndexingIterator<[(name: String, value: String)]> {
        fields.makeIterator()
    }

    /// Equal when the fields are the same names (exact case) and values in the same order.
    public static func == (lhs: HTTPHeaders, rhs: HTTPHeaders) -> Bool {
        lhs.fields.count == rhs.fields.count
            && zip(lhs.fields, rhs.fields).allSatisfy { $0.name == $1.name && $0.value == $1.value }
    }
}

/// What a request sends as its body.
public enum HTTPBody: Sendable, Equatable {
    case none
    case bytes(Data)
    /// A file the transport streams from disk. The caller sets Content-Length;
    /// the transport does not read the file into memory.
    case file(URL)
}

public struct HTTPRequest: Sendable, Equatable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: HTTPHeaders
    public var body: HTTPBody
    /// Seconds before the transport gives up; nil means the transport's default.
    public var timeout: TimeInterval?

    public init(method: HTTPMethod, url: URL, headers: HTTPHeaders = HTTPHeaders(),
                body: HTTPBody = .none, timeout: TimeInterval? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: HTTPHeaders
    public var body: Data

    public init(status: Int, headers: HTTPHeaders = HTTPHeaders(), body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// Sends one HTTP request. The only way EarshotCore reaches the network.
public protocol HTTPTransport: Sendable {
    /// Returns the response for any HTTP status, 4xx and 5xx included: an error
    /// status is a returned `HTTPResponse`, never a thrown error. Throws only
    /// when no response arrived (no connection, timeout, TLS failure,
    /// cancellation).
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}
