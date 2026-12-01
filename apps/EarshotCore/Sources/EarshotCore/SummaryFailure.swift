import Foundation

/// Why a summary did not arrive, as a case the app can explain to the user.
public enum SummaryFailureReason: Sendable, Equatable, CaseIterable {
    case doesNotFit          // the transcript and instructions do not fit the model's context
    case cutOff              // the summary was cut off
    case notConfigured       // earmark has no summary model
    case transcriptTooLong   // submit: 413, or 422 for a transcript over the server's cap
    case other               // anything else

    /// Contract section 8 texts in match order: Python's _FAIL_HINTS prefixes.
    public static let jobErrorPatterns: [(text: String, reason: SummaryFailureReason)] = [
        ("the transcript and instructions do not fit the model's context", .doesNotFit),
        ("the summary was cut off", .cutOff),
        ("summaries are not configured", .notConfigured),
    ]

    /// The first pattern whose text occurs in `error` (case-sensitive,
    /// compared as UTF-8 bytes, like Python's `in`); `.other` for nil, empty or
    /// no match.
    public static func classify(jobError error: String?) -> SummaryFailureReason {
        guard let error, !error.isEmpty else { return .other }
        for pattern in jobErrorPatterns where containsUTF8(error, pattern.text) {
            return pattern.reason
        }
        return .other
    }

    /// One line: what happened.
    public var message: String {
        switch self {
        case .doesNotFit: return "This meeting is too long for the summary model."
        case .cutOff: return "The summary was cut off before the model finished."
        case .notConfigured: return "Summaries are not set up on earmark."
        case .transcriptTooLong: return "This transcript is longer than earmark accepts for a summary."
        case .other: return "The summary failed."
        }
    }

    /// One line: what the user can do.
    public var hint: String {
        switch self {
        case .doesNotFit: return "Ask the person who runs earmark to give the model a larger context."
        case .cutOff: return "Ask the person who runs earmark to raise the summary length limit, then tap Summarize again."
        case .notConfigured: return "Ask the person who runs earmark to set up a summary model."
        case .transcriptTooLong: return "Ask the person who runs earmark to raise its transcript limit."
        case .other: return "Tap Summarize to try again. If it keeps failing, tell the person who runs earmark."
        }
    }

    /// The iPhone's `hint`, or the Mac's wording ("click") for the two that say "tap".
    public func hint(for platform: AppPlatform) -> String {
        guard platform == .mac else { return hint }
        switch self {
        case .cutOff:
            return "Ask the person who runs earmark to raise the summary length limit, then click Summarize again."
        case .other:
            return "Click Summarize to try again. If it keeps failing, tell the person who runs earmark."
        case .doesNotFit, .notConfigured, .transcriptTooLong:
            return hint
        }
    }

    /// Substring test on UTF-8 bytes, exactly Python's `needle in text`.
    /// `String.contains` compares Characters, so a combining mark after the
    /// needle would hide it.
    static func containsUTF8(_ text: String, _ needle: String) -> Bool {
        let hay = Array(text.utf8)
        let pin = Array(needle.utf8)
        if pin.isEmpty { return true }
        if pin.count > hay.count { return false }
        for start in 0...(hay.count - pin.count) where hay[start] == pin[0] {
            if hay[start..<(start + pin.count)].elementsEqual(pin) { return true }
        }
        return false
    }
}

/// Why a summary did not arrive. Thrown by later steps; built here.
public struct SummaryFailure: Error, Sendable, Equatable {
    public let reason: SummaryFailureReason
    /// earmark's own text, verbatim and untrusted: the job's `error`, or the
    /// job's status when `error` is null, or the EarmarkError's detail.
    public let detail: String

    public init(reason: SummaryFailureReason, detail: String) {
        self.reason = reason
        self.detail = detail
    }

    /// nil unless the job's status is failed or skipped.
    public init?(job: EarmarkJob) {
        switch job.status {
        case .failed, .skipped: break
        default: return nil
        }
        self.reason = SummaryFailureReason.classify(jobError: job.error)
        self.detail = job.error ?? job.status.rawValue
    }

    /// `.notConfigured` for reason `.summariesNotConfigured`; `.transcriptTooLong`
    /// for status 413, or 422 whose detail starts with "transcript is too long";
    /// nil for any other error.
    public init?(submitError error: EarmarkError) {
        if error.reason == .summariesNotConfigured {
            self.reason = .notConfigured
        } else if error.status == 413
                    || (error.status == 422 && error.detail.utf8.starts(with: "transcript is too long".utf8)) {
            self.reason = .transcriptTooLong
        } else {
            return nil
        }
        self.detail = error.detail
    }
}
