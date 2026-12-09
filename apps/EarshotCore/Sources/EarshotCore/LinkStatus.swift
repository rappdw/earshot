import Foundation

/// Fixed texts of the Add Link feature (DESIGN 4.17).
public enum LinkText {
    /// The Add Link sheet's footer.
    public static let privacyNote = "\(AppName.display) sends only the link to earmark. earmark then downloads the audio from the link's site, which sees earmark's address, and transcribes it."
    public static let removeTitle = "Remove this link?"
    public static let removeMessage = "\(AppName.display) stops following it, and earmark's job is deleted."
    public static let kind = "Link"
    public static let sourcePrefix = "Link: "
}

/// Why a link job failed, as its row shows it. earmark's text is untrusted and
/// is shown verbatim, as plain text.
public enum LinkProblem: Error, Sendable, Equatable {
    /// earmark's own text, verbatim.
    case earmark(detail: String)
    /// LinksUnsupportedError.
    case unsupported
    case lost
    case earmarkError(status: Int?, detail: String)
    case unknownLanguage
    case couldNotSave
    case unexpected

    /// .failed and .skipped give earmark(detail); .refused with no status is
    /// unsupported, with a status earmark(detail); .lost gives lost; .emptySummary
    /// is unexpected.
    public init(_ failure: JobFailure) {
        switch failure.reason {
        case .failed, .skipped: self = .earmark(detail: failure.detail)
        case .refused: self = failure.status == nil ? .unsupported : .earmark(detail: failure.detail)
        case .lost: self = .lost
        case .emptySummary: self = .unexpected
        }
    }

    /// Shown when earmark's job ended with no text (JobRunner's fallback is the status word).
    public static let noTextMessage = "earmark could not transcribe this link."

    public var message: String {
        switch self {
        case .earmark(let detail):
            if detail.isEmpty || detail == JobStatus.failed.rawValue || detail == JobStatus.skipped.rawValue {
                return Self.noTextMessage
            }
            return detail
        case .unsupported: return LinksUnsupportedError.message
        case .lost: return "earmark lost the job several times."
        case .earmarkError(let status, let detail):
            return TranscriptionProblem.earmarkError(status: status, detail: detail).message
        case .unknownLanguage: return TranscriptionProblem.unknownLanguage.message
        case .couldNotSave: return "\(AppName.display) could not save the transcript."
        case .unexpected: return "Something went wrong. Tap Retry."
        }
    }
}

public enum LinkStatus: Sendable, Equatable {
    case sending, waiting, transcribing
    case waitingForEarmark(WaitReason)
    case failed(LinkProblem)

    public var text: String {
        switch self {
        case .sending: return "Sending to earmark"
        case .waiting: return "Waiting"
        case .transcribing: return "Transcribing"
        case .waitingForEarmark(let reason): return TranscriptionStatus.waitingForEarmark(reason).text
        case .failed(let problem): return problem.message
        }
    }

    /// True only for .failed.
    public var canRetry: Bool { isFailure }

    /// True only for .failed.
    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// One link in progress, as the list shows it.
public struct LinkRow: Sendable, Equatable, Identifiable {
    /// The entry id.
    public let id: String
    /// link.host
    public let title: String
    public let addedAt: Date
    public let status: LinkStatus

    public init(id: String, title: String, addedAt: Date, status: LinkStatus) {
        self.id = id
        self.title = title
        self.addedAt = addedAt
        self.status = status
    }
}

public struct LinkFacts: Sendable, Equatable {
    public var saved: JobState
    public var isBusy: Bool
    public var held: LinkStatus?
    public var retryRequested: Bool

    public init(saved: JobState, isBusy: Bool, held: LinkStatus?, retryRequested: Bool) {
        self.saved = saved
        self.isBusy = isBusy
        self.held = held
        self.retryRequested = retryRequested
    }
}

public enum LinkStep: Sendable, Equatable { case leave, show(LinkStatus), run, startOver }

public enum LinkPlan {
    /// First match wins:
    /// 1. busy: leave.
    /// 2. the saved job failed: start over when a retry was asked, else show it.
    /// 3. a held failure that was not retried: show it.
    /// 4. otherwise run (sending, polling, finishing, a held wait, a retried held failure).
    public static func decide(_ facts: LinkFacts) -> LinkStep {
        if facts.isBusy { return .leave }
        if facts.saved.phase == .failed {
            if facts.retryRequested { return .startOver }
            return .show(.failed(facts.saved.failure.map(LinkProblem.init) ?? .unexpected))
        }
        if let held = facts.held, held.isFailure, !facts.retryRequested { return .show(held) }
        return .run
    }
}
