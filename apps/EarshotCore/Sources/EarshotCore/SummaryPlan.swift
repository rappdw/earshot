import Foundation

/// What PhoneSummarizer knows about one meeting when it decides.
public struct MeetingSummaryFacts: Sendable, Equatable {
    /// transcript.json or transcript.md is a file.
    public var hasTranscript: Bool
    /// The summarizer has a task for this folder.
    public var isBusy: Bool
    /// MeetingJobStateFile(folder, .summary).load().
    public var saved: JobState?
    /// nil when not computed.
    public var currentKey: Result<String, SummaryProblem>?
    /// The in-memory status from this process.
    public var held: SummaryStatus?
    public var tapped: Bool

    public init(hasTranscript: Bool, isBusy: Bool, saved: JobState?,
                currentKey: Result<String, SummaryProblem>?, held: SummaryStatus?, tapped: Bool) {
        self.hasTranscript = hasTranscript
        self.isBusy = isBusy
        self.saved = saved
        self.currentKey = currentKey
        self.held = held
        self.tapped = tapped
    }
}

public enum SummaryStep: Sendable, Equatable {
    case leave
    case show(SummaryStatus)
    /// JobRunner.run.
    case run(startOver: Bool)
    /// JobRunner.finish: DELETE and clear, no submit.
    case finish(JobState)
}

public enum SummaryPlan {
    /// The first matching rule wins (step 15, 4.2).
    public static func decide(_ facts: MeetingSummaryFacts) -> SummaryStep {
        if facts.isBusy { return .leave }
        if !facts.hasTranscript { return .show(.none) }
        if facts.tapped {
            if case .failure(let problem)? = facts.currentKey { return .show(.failed(problem)) }
            if let phase = facts.saved?.phase, phase == .failed || phase == .deleting {
                return .run(startOver: true)
            }
            return .run(startOver: false)
        }
        if let held = facts.held, held.isFailure { return .show(held) }
        guard let saved = facts.saved else { return .show(.none) }
        switch saved.phase {
        case .failed:
            if let failure = saved.failure { return .show(.failed(.earmark(failure.summaryFailure))) }
            return .show(.failed(.unexpected))
        case .deleting:
            return .finish(saved)
        case .submitting, .waiting, .done:
            guard case .success(let key)? = facts.currentKey, key == saved.key else { return .show(.none) }
            return .run(startOver: false)
        }
    }
}
