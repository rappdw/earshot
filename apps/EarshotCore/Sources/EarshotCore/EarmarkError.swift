import Foundation

/// An earmark call failed. `status` is the HTTP status, or nil when no
/// response arrived. `detail` is earmark's `detail` text (untrusted: show it
/// as plain text only), or, with no response, why the request failed.
public struct EarmarkError: Error, Sendable, Equatable, CustomStringConvertible {
    public let status: Int?
    public let detail: String

    public static let maxDetailLength = 500
    public static let maxRawBodyLength = 200

    public init(status: Int?, detail: String) {
        self.status = status
        self.detail = detail
    }

    /// Builds the error from a response earmark sent (any status).
    public init(response: HTTPResponse) {
        self.status = response.status
        if let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
           let text = object["detail"] as? String {
            self.detail = String(text.prefix(Self.maxDetailLength))
        } else if !response.body.isEmpty {
            let raw = String(decoding: response.body, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.detail = String(raw.prefix(Self.maxRawBodyLength))
        } else {
            self.detail = ""
        }
    }

    /// The request got no response. `detail` is the error's localizedDescription.
    public init(noResponse error: any Error) {
        self.status = nil
        self.detail = String(error.localizedDescription.prefix(Self.maxDetailLength))
    }

    public var description: String {
        if let status {
            return detail.isEmpty ? "HTTP \(status)" : "HTTP \(status): \(detail)"
        }
        return detail.isEmpty ? "no response from earmark" : "no response from earmark: \(detail)"
    }
}
