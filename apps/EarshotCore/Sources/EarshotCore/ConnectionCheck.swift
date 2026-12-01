import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ConnectionInfo: Sendable, Equatable {
    /// whoami's label as sent (untrusted: show as text). nil from the fallback or when absent.
    public let label: String?
    /// whoami's api_version parsed; nil from the fallback, when absent, or not a version.
    public let apiVersion: EarmarkAPIVersion?
    /// false when whoami was 404 and the fallback proved the token.
    public let hasWhoami: Bool
    /// apiVersion?.supportsCalls ?? false
    public var supportsCalls: Bool { apiVersion?.supportsCalls ?? false }

    public init(label: String?, apiVersion: EarmarkAPIVersion?, hasWhoami: Bool) {
        self.label = label
        self.apiVersion = apiVersion
        self.hasWhoami = hasWhoami
    }
}

public enum ConnectionFailure: Sendable, Equatable {
    case cannotReach               // no response
    case tlsFailure                // /healthz threw a TLS error
    case notEarmark                // an answer earmark would not give
    case unavailable(status: Int)  // a 5xx
    case tokenRejected             // 401 on the token request

    /// One or two plain sentences. Never earmark's detail, the URL or the token.
    public var message: String {
        switch self {
        case .cannotReach:
            return "Could not reach earmark at this address. Check the address, and that WireGuard or the home network is connected."
        case .tlsFailure:
            return "The secure connection failed. Check that the certificate profile from the operator is installed and trusted on this device."
        case .notEarmark:
            return "Something answered at this address, but it is not earmark. Check the address."
        case .unavailable(let status):
            return "earmark is not answering right now (HTTP \(status)). Try again in a moment."
        case .tokenRejected:
            return "earmark did not accept this token. Check it, or ask the operator for a new one."
        }
    }
}

public enum ConnectionCheckResult: Sendable, Equatable {
    case accepted(ConnectionInfo)
    case failed(ConnectionFailure)
}

/// Proves a URL and a token against earmark with GET requests only.
public struct ConnectionCheck: Sendable {
    public static let healthTimeout: TimeInterval = 20

    private let transport: any HTTPTransport
    private let makeProbeID: @Sendable () -> JobID

    /// makeProbeID is the random job id of the pre-1.2 fallback.
    public init(transport: any HTTPTransport,
                makeProbeID: @escaping @Sendable () -> JobID = ConnectionCheck.randomProbeID) {
        self.transport = transport
        self.makeProbeID = makeProbeID
    }

    /// Throws only CancellationError. Every other outcome is a result.
    public func run(endpoint: EarmarkEndpoint, token: EarmarkToken) async throws -> ConnectionCheckResult {
        try Task.checkCancellation()
        if let failure = try await checkHealth(endpoint) { return .failed(failure) }

        let client = EarmarkClient(endpoint: endpoint, token: token, transport: transport)
        try Task.checkCancellation()
        do {
            let identity = try await client.whoami()
            return .accepted(ConnectionInfo(label: identity.label, apiVersion: identity.apiVersion,
                                            hasWhoami: true))
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as EarmarkError {
            guard case .notFound = error.reason else { return .failed(Self.failure(for: error)) }
        } catch {
            return .failed(.cannotReach)
        }

        // whoami was 404: a server older than 1.2. A job id nobody holds is
        // 404 with a good token and 401 with a bad one.
        try Task.checkCancellation()
        do {
            _ = try await client.job(makeProbeID())
            return .failed(.notEarmark)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as EarmarkError {
            if case .notFound = error.reason {
                return .accepted(ConnectionInfo(label: nil, apiVersion: nil, hasWhoami: false))
            }
            return .failed(Self.failure(for: error))
        } catch {
            return .failed(.cannotReach)
        }
    }

    /// 32 lowercase hex digits from a fresh UUID.
    public static func randomProbeID() -> JobID {
        let text = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        return JobID(text)!
    }

    /// URLError, or NSError in NSURLErrorDomain, with code -1206...-1200.
    public static func isTLSFailure(_ error: any Error) -> Bool {
        let range = -1206...(-1200)
        if let urlError = error as? URLError { return range.contains(urlError.errorCode) }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && range.contains(ns.code)
    }

    // MARK: Internals

    /// nil when /healthz answered as earmark does.
    private func checkHealth(_ endpoint: EarmarkEndpoint) async throws -> ConnectionFailure? {
        var headers = HTTPHeaders()
        headers["Accept"] = "application/json"
        let request = HTTPRequest(method: .get, url: endpoint.url(path: "/healthz"), headers: headers,
                                  timeout: Self.healthTimeout)
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            return Self.isTLSFailure(error) ? .tlsFailure : .cannotReach
        }
        if (500...599).contains(response.status) { return .unavailable(status: response.status) }
        guard response.status == 200,
              let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              object["status"] as? String == "ok"
        else { return .notEarmark }
        return nil
    }

    private static func failure(for error: EarmarkError) -> ConnectionFailure {
        switch error.reason {
        case .unauthorized: return .tokenRejected
        case .noResponse: return .cannotReach
        case .unavailable: return .unavailable(status: error.status ?? 503)
        case .other(let status) where (500...599).contains(status): return .unavailable(status: status)
        default: return .notEarmark
        }
    }
}
