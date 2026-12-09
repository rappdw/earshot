import Foundation

/// Why a summary is not shown, as the Summary tab explains it. earmark's text
/// is untrusted and is shown verbatim, as plain text.
public enum SummaryProblem: Error, Sendable, Equatable {
    /// Anything earmark said: a job failure, a refusal, an error answer.
    case earmark(SummaryFailure)
    /// summaryInput() threw or returned nil.
    case transcriptUnreadable
    /// EarmarkRequestError.emptyTranscript.
    case transcriptEmpty
    /// notes.md or the job state could not be written.
    case couldNotSave
    /// Anything else: no client, JobRunnerError, other request errors.
    case unexpected

    public var message: String {
        switch self {
        case .earmark(let failure): return failure.reason.message
        case .transcriptUnreadable: return "The transcript could not be read."
        case .transcriptEmpty: return "The transcript has no text to summarize."
        case .couldNotSave: return "\(AppName.display) could not save the summary."
        case .unexpected: return "Something went wrong."
        }
    }

    /// earmark's text, verbatim; nil for local problems and for an empty detail.
    public var detail: String? {
        if case .earmark(let failure) = self, !failure.detail.isEmpty { return failure.detail }
        return nil
    }

    public var hint: String {
        switch self {
        case .earmark(let failure): return failure.reason.hint
        case .transcriptUnreadable: return "Tap Summarize to try again."
        case .transcriptEmpty: return "There is nothing to summarize in this recording."
        case .couldNotSave: return "Free some space and tap Summarize again."
        case .unexpected: return "Tap Summarize to try again."
        }
    }

    /// The iPhone's `hint`, or the Mac's wording ("click").
    public func hint(for platform: AppPlatform) -> String {
        guard platform == .mac else { return hint }
        switch self {
        case .earmark(let failure): return failure.reason.hint(for: .mac)
        case .transcriptUnreadable, .unexpected: return "Click Summarize to try again."
        case .couldNotSave: return "Free some space and click Summarize again."
        case .transcriptEmpty: return hint
        }
    }

    /// The message, then "earmark said: " and the detail when there is one, then the hint.
    public var displayLines: [String] { displayLines(for: .iPhone) }

    public func displayLines(for platform: AppPlatform) -> [String] {
        var lines = [message]
        if let detail { lines.append("earmark said: " + detail) }
        lines.append(hint(for: platform))
        return lines
    }
}

public enum SummaryStatus: Sendable, Equatable {
    case none
    case sending
    case queued
    case summarizing
    case waitingForEarmark(WaitReason)
    case failed(SummaryProblem)

    /// The row's line; "" for .none.
    public var text: String {
        switch self {
        case .none: return ""
        case .sending: return "Sending for a summary"
        case .queued: return "Summary waiting"
        case .summarizing: return "Summarizing"
        case .waitingForEarmark(.unreachable):
            return "Summary waiting for earmark. \(AppName.display) tries again when you open it."
        case .waitingForEarmark(.tokenRejected):
            return "Summary waiting for earmark. It did not accept the token."
        case .failed(let problem): return "Summary failed: " + problem.message
        }
    }

    /// The iPhone's `text`, or the Mac's wording for the status that differs.
    public func text(for platform: AppPlatform) -> String {
        if platform == .mac, case .waitingForEarmark(.unreachable) = self {
            return "Summary waiting for earmark. \(AppName.display) tries again every few minutes."
        }
        return text
    }

    /// .none gives "Summarized" when the meeting has notes, else ""; every other status gives `text`.
    public func rowText(hasNotes: Bool) -> String { rowText(hasNotes: hasNotes, platform: .iPhone) }

    public func rowText(hasNotes: Bool, platform: AppPlatform) -> String {
        if case .none = self { return hasNotes ? "Summarized" : "" }
        return text(for: platform)
    }

    /// .sending, .queued, .summarizing.
    public var isWorking: Bool {
        switch self {
        case .sending, .queued, .summarizing: return true
        case .none, .waitingForEarmark, .failed: return false
        }
    }

    /// .failed.
    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// What the Summary tab shows.
public struct SummaryPanel: Sendable, Equatable {
    public let showsSummarize: Bool
    public let summarizeTitle: String
    public let isWorking: Bool
    public let statusText: String?
    public let failureLines: [String]

    public init(status: SummaryStatus, hasNotes: Bool) {
        self.init(status: status, hasNotes: hasNotes, platform: .iPhone)
    }

    public init(status: SummaryStatus, hasNotes: Bool, platform: AppPlatform) {
        showsSummarize = !status.isWorking
        summarizeTitle = hasNotes ? "Summarize again" : "Summarize"
        isWorking = status.isWorking
        switch status {
        case .sending, .queued, .summarizing, .waitingForEarmark:
            statusText = status.text(for: platform)
        case .none, .failed:
            statusText = nil
        }
        if case .failed(let problem) = status {
            failureLines = problem.displayLines(for: platform)
        } else {
            failureLines = []
        }
    }
}
