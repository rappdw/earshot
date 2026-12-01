import Foundation

public enum TokenHolderStatus: Sendable, Equatable {
    case checking
    case named(String)   // a label that passed TokenHolder.displayLabel
    case unnamed         // 200 with no showable label, an unreadable body, or another 4xx
    case notReported     // whoami answered 404: a server older than 1.2
    case unreachable     // no response, a 5xx, or a non-earmark error
    case rejected        // 401

    public var text: String {
        switch self {
        case .checking: return "Asking earmark whose token this is\u{2026}"
        case .named(let label): return "The stored token belongs to " + label + "."
        case .unnamed: return "earmark did not say whose token this is."
        case .notReported:
            return "This earmark does not say whose token this is. It needs version 1.2 or later."
        case .unreachable: return "Could not reach earmark to ask whose token this is."
        case .rejected: return "earmark no longer accepts the stored token."
        }
    }
}

public enum TokenHolder {
    public static let maxLabelScalars = 64

    /// Trimmed of whitespace and newlines; nil when nil, empty, longer than
    /// maxLabelScalars Unicode scalars, or holding any scalar whose general
    /// category is control, format, line separator, paragraph separator,
    /// surrogate, private use or unassigned. Otherwise the trimmed text.
    public static func displayLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= maxLabelScalars else { return nil }
        for scalar in trimmed.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator,
                 .surrogate, .privateUse, .unassigned:
                return nil
            default:
                continue
            }
        }
        return trimmed
    }

    /// .named(label) when displayLabel(identity.label) is non-nil, else .unnamed.
    public static func status(for identity: EarmarkIdentity) -> TokenHolderStatus {
        if let label = displayLabel(identity.label) { return .named(label) }
        return .unnamed
    }

    /// nil for CancellationError. EarmarkError: .unauthorized -> .rejected;
    /// .notFound -> .notReported; .noResponse, .unavailable, and any status
    /// 500...599 -> .unreachable; anything else -> .unnamed. Any other error
    /// -> .unreachable.
    public static func status(for error: any Error) -> TokenHolderStatus? {
        if error is CancellationError { return nil }
        guard let failure = error as? EarmarkError else { return .unreachable }
        switch failure.reason {
        case .unauthorized: return .rejected
        case .notFound: return .notReported
        case .noResponse, .unavailable: return .unreachable
        default:
            if let code = failure.status, (500...599).contains(code) { return .unreachable }
            return .unnamed
        }
    }

    /// One GET /v1/whoami through `transport` with the token. Throws only
    /// CancellationError (checked before sending, and when the task was
    /// cancelled while it ran).
    public static func lookUp(endpoint: EarmarkEndpoint, token: EarmarkToken,
                              transport: any HTTPTransport) async throws -> TokenHolderStatus {
        try Task.checkCancellation()
        let client = EarmarkClient(endpoint: endpoint, token: token, transport: transport)
        let result: TokenHolderStatus
        do {
            result = status(for: try await client.whoami())
        } catch {
            guard let mapped = status(for: error) else { throw CancellationError() }
            result = mapped
        }
        try Task.checkCancellation()
        return result
    }
}
