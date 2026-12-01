import Foundation

/// Reports a 401 to a request that carried a token. Wrap the transport every
/// earmark client after setup uses.
public struct TokenRejectionWatch: HTTPTransport {
    private let base: any HTTPTransport
    private let onRejected: @Sendable () async -> Void

    public init(wrapping base: any HTTPTransport, onRejected: @escaping @Sendable () async -> Void) {
        self.base = base
        self.onRejected = onRejected
    }

    /// Forwards to base. When isTokenRejection, awaits onRejected() before
    /// returning the response unchanged. Errors pass through.
    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let response = try await base.send(request)
        if Self.isTokenRejection(request: request, response: response) {
            await onRejected()
        }
        return response
    }

    /// 401 to a request that had an Authorization header.
    public static func isTokenRejection(request: HTTPRequest, response: HTTPResponse) -> Bool {
        response.status == 401 && request.headers["Authorization"] != nil
    }
}

extension EarmarkError {
    /// reason == .unauthorized. For answers that do not pass through a
    /// transport (background uploads).
    public var isTokenRejection: Bool { reason == .unauthorized }
}
