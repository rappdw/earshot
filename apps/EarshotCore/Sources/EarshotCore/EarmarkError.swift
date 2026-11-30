import Foundation

/// An earmark call failed. `status` is the HTTP status, or nil when no
/// response arrived. `detail` is earmark's `detail` text (untrusted: show it
/// as plain text only), or, with no response, why the request failed.
/// `reason` is the same failure as a case a caller can switch on.
public struct EarmarkError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Reason: Sendable, Equatable {
        case unauthorized                           // 401
        case notFound                               // 404
        case conflict                               // 409
        case gone                                   // 410
        case tooLarge                               // 413
        case unsupportedMediaType                   // 415
        case rejected                               // 422
        case unavailable(retryAfter: TimeInterval?) // 503
        case noResponse                             // status nil
        case unexpectedResponse                     // an accepted status whose body could not be read
        case summariesNotConfigured                 // 503 on POST /v1/summaries: summaries are not configured
        case other(status: Int)                     // any other status
    }

    public let status: Int?
    public let detail: String
    public let reason: Reason

    public static let maxDetailLength = 500
    public static let maxRawBodyLength = 200
    public static let redactedMarker = "[redacted]"

    /// From `Retry-After` for a 503 only; nil otherwise.
    public var retryAfter: TimeInterval? {
        if case .unavailable(let seconds) = reason { return seconds }
        return nil
    }

    public init(status: Int?, detail: String) {
        self.status = status
        self.detail = detail
        self.reason = Self.reason(forStatus: status, retryAfter: nil)
    }

    public init(status: Int?, detail: String, reason: Reason) {
        self.status = status
        self.detail = detail
        self.reason = reason
    }

    /// Builds the error from a response earmark sent (any status).
    public init(response: HTTPResponse) {
        self.init(response: response, redacting: [])
    }

    /// As `init(response:)`, replacing each secret with `[redacted]` before the
    /// text is cut, so no part of a secret survives at the cut.
    public init(response: HTTPResponse, redacting secrets: [String]) {
        self.status = response.status
        if let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
           let text = object["detail"] as? String {
            self.detail = String(Self.redact(text, secrets).prefix(Self.maxDetailLength))
        } else if !response.body.isEmpty {
            let raw = String(decoding: response.body, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.detail = String(Self.redact(raw, secrets).prefix(Self.maxRawBodyLength))
        } else {
            self.detail = ""
        }
        let retry: TimeInterval? = response.status == 503
            ? Self.parseRetryAfter(response.headers["Retry-After"]) : nil
        self.reason = Self.reason(forStatus: response.status, retryAfter: retry)
    }

    /// The request got no response. `detail` is the error's localizedDescription.
    public init(noResponse error: any Error) {
        self.init(noResponse: error, redacting: [])
    }

    public init(noResponse error: any Error, redacting secrets: [String]) {
        self.status = nil
        self.detail = String(Self.redact(error.localizedDescription, secrets).prefix(Self.maxDetailLength))
        self.reason = .noResponse
    }

    /// An accepted status whose body could not be read. `route` is a template
    /// such as "GET /v1/jobs/{id}": no id, no body text.
    public static func unexpectedResponse(_ response: HTTPResponse, route: String) -> EarmarkError {
        EarmarkError(status: response.status,
                     detail: "earmark's answer to \(route) could not be read",
                     reason: .unexpectedResponse)
    }

    public var description: String {
        if let status {
            return detail.isEmpty ? "HTTP \(status)" : "HTTP \(status): \(detail)"
        }
        return detail.isEmpty ? "no response from earmark" : "no response from earmark: \(detail)"
    }

    private static func reason(forStatus status: Int?, retryAfter: TimeInterval?) -> Reason {
        guard let status else { return .noResponse }
        switch status {
        case 401: return .unauthorized
        case 404: return .notFound
        case 409: return .conflict
        case 410: return .gone
        case 413: return .tooLarge
        case 415: return .unsupportedMediaType
        case 422: return .rejected
        case 503: return .unavailable(retryAfter: retryAfter)
        default: return .other(status: status)
        }
    }

    private static func redact(_ text: String, _ secrets: [String]) -> String {
        var out = text
        for secret in secrets where !secret.isEmpty {
            out = out.replacingOccurrences(of: secret, with: redactedMarker)
        }
        return out
    }

    /// 1 to 9 ASCII digits after trimming whitespace; anything else is nil.
    private static func parseRetryAfter(_ value: String?) -> TimeInterval? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = trimmed.unicodeScalars
        guard (1...9).contains(scalars.count),
              scalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
              let n = Int(trimmed) else { return nil }
        return TimeInterval(n)
    }
}
