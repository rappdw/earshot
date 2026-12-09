import Foundation

/// Why a meeting's transcription failed, as the row shows it. earmark's text
/// is untrusted and is inserted verbatim.
public enum TranscriptionProblem: Error, Sendable, Equatable {
    case jobFailed(detail: String)
    case refused(status: Int?, detail: String)
    case lost
    case unreadableAudio
    case unknownLanguage
    case couldNotStage
    case earmarkError(status: Int?, detail: String)
    case couldNotSave
    case unexpected
    /// earmark has no POST /v1/calls; nothing was uploaded (the Mac, step 20).
    case callsUnsupported(serverVersion: EarmarkAPIVersion?)

    /// `.failed` becomes jobFailed, `.refused` refused, `.lost` lost; the
    /// other reasons are unexpected here.
    public init(_ failure: JobFailure) {
        switch failure.reason {
        case .failed: self = .jobFailed(detail: failure.detail)
        case .refused: self = .refused(status: failure.status, detail: failure.detail)
        case .lost: self = .lost
        case .skipped, .emptySummary: self = .unexpected
        }
    }

    public var message: String {
        switch self {
        case .jobFailed(let detail):
            return "earmark could not transcribe it" + (detail.isEmpty ? "." : " (\(detail)).")
        case .refused(let status, let detail):
            return "earmark refused the recording" + Self.httpPart(status) + Self.detailPart(detail)
        case .lost:
            return "earmark lost the job several times."
        case .unreadableAudio:
            return "The recording's audio could not be read."
        case .unknownLanguage:
            return "The language in Settings is not one earmark knows."
        case .couldNotStage:
            return "\(AppName.display) could not prepare the upload. Free some space and tap Retry."
        case .earmarkError(let status, let detail):
            return "earmark answered with an error" + Self.httpPart(status) + Self.detailPart(detail)
        case .couldNotSave:
            return "\(AppName.display) could not save the transcript."
        case .unexpected:
            return "Something went wrong. Tap Retry."
        case .callsUnsupported(let serverVersion):
            return CallsUnsupportedError(serverVersion: serverVersion).description
        }
    }

    /// The iPhone's wording, or the Mac's: two messages say "click" there.
    public func message(for platform: AppPlatform) -> String {
        switch (platform, self) {
        case (.mac, .couldNotStage):
            return "\(AppName.display) could not prepare the upload. Free some space and click Retry."
        case (.mac, .unexpected):
            return "Something went wrong. Click Retry."
        default:
            return message
        }
    }

    private static func httpPart(_ status: Int?) -> String {
        status.map { " (HTTP \($0))" } ?? ""
    }

    private static func detailPart(_ detail: String) -> String {
        detail.isEmpty ? "" : ": \(detail)"
    }
}

public enum WaitReason: String, Sendable, CaseIterable { case unreachable, tokenRejected }

public enum TranscriptionStatus: Sendable, Equatable {
    /// Nothing to show from this step (recording, saving, no audio, ignored).
    case notNeeded
    case uploading(percent: Int?)
    case waiting
    case transcribing
    case done
    case waitingForEarmark(WaitReason)
    case failed(TranscriptionProblem)
    /// iPhone (step 24m): every byte of the upload was sent and no answer
    /// came for UploadAnswerWait.threshold. The system keeps retrying it.
    case awaitingAnswer

    /// "" for .notNeeded.
    public var text: String {
        switch self {
        case .notNeeded: return ""
        case .uploading(let percent): return percent.map { "Uploading \($0)%" } ?? "Uploading"
        case .waiting: return "Waiting"
        case .transcribing: return "Transcribing"
        case .done: return "Done"
        case .waitingForEarmark(.unreachable):
            return "Waiting for earmark. \(AppName.display) tries again when you open it."
        case .waitingForEarmark(.tokenRejected):
            return "Waiting for earmark. It did not accept the token."
        case .failed(let problem): return "Failed: " + problem.message
        case .awaitingAnswer:
            return "Uploading, waiting for earmark's answer. Nothing is lost; \(AppName.display) keeps trying."
        }
    }

    /// The iPhone's `text`, or the Mac's wording for the two statuses that differ.
    public func text(for platform: AppPlatform) -> String {
        guard platform == .mac else { return text }
        switch self {
        case .waitingForEarmark(.unreachable):
            return "Waiting for earmark. \(AppName.display) tries again every few minutes."
        case .failed(let problem):
            return "Failed: " + problem.message(for: .mac)
        default:
            return text
        }
    }

    /// True only for .failed.
    public var canRetry: Bool {
        if case .failed = self { return true }
        return false
    }

    public var isDone: Bool { self == .done }

    /// True for .uploading, .awaitingAnswer, .waiting and .transcribing.
    public var isInFlight: Bool {
        switch self {
        case .uploading, .awaitingAnswer, .waiting, .transcribing: return true
        case .notNeeded, .done, .waitingForEarmark, .failed: return false
        }
    }
}

public enum UploadPercent {
    /// nil when expected <= 0; else floor(100 * sent / expected) clamped to 0...100.
    public static func of(sent: Int64, expected: Int64) -> Int? {
        guard expected > 0 else { return nil }
        let clamped = min(max(sent, 0), expected)
        let value = (100.0 * Double(clamped) / Double(expected)).rounded(.down)
        return min(100, max(0, Int(value)))
    }
}

/// When an iPhone upload whose bytes are all sent stops showing a percentage (step 24m).
public enum UploadAnswerWait {
    /// 2 minutes: earmark answers within seconds of the last byte, and iOS's
    /// quick silent retries are spent by then (DESIGN 4.8).
    public static let threshold: TimeInterval = 120

    /// sentAt nil: .uploading(percent: percent).
    /// now - sentAt >= threshold: .awaitingAnswer.
    /// Otherwise: .uploading(percent: percent ?? 100).
    /// A now before sentAt counts as no time passed.
    public static func status(percent: Int?, sentAt: Date?, now: Date) -> TranscriptionStatus {
        guard sentAt != nil else { return .uploading(percent: percent) }
        guard remaining(sentAt: sentAt, now: now) != nil else { return .awaitingAnswer }
        return .uploading(percent: percent ?? 100)
    }

    /// Seconds until status(...) becomes .awaitingAnswer: nil when sentAt is
    /// nil or the threshold has passed; else threshold - max(0, now - sentAt),
    /// so never more than threshold.
    public static func remaining(sentAt: Date?, now: Date) -> TimeInterval? {
        guard let sentAt else { return nil }
        let left = threshold - max(0, now.timeIntervalSince(sentAt))
        return left > 0 ? left : nil
    }
}
