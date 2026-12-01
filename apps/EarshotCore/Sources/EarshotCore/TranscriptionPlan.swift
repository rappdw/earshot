import Foundation

/// What the planner needs to know about one meeting. Gathered by the
/// transcriber; `decide` does no I/O.
public struct MeetingTranscriptionFacts: Sendable, Equatable {
    /// RecordingFinisher.isUnfinished.
    public var isUnfinished: Bool
    /// transcript.json is a file.
    public var hasTranscript: Bool
    /// .earshot-ignore is a file.
    public var isIgnored: Bool
    /// Size of the far channel's audio, nil when there is none.
    public var audioBytes: Int64?
    /// The `far` slot of .earmark.json.
    public var saved: JobState?
    /// The request key for the audio and settings now; nil when there is no audio.
    public var currentKey: Result<String, TranscriptionProblem>?
    /// A running upload's ticket names the saved key.
    public var uploadInFlight: Bool
    /// The transcriber already has a task for this folder.
    public var isBusy: Bool
    /// An in-memory .failed or .waitingForEarmark from this process.
    public var held: TranscriptionStatus?
    public var retryRequested: Bool

    public init(isUnfinished: Bool = false, hasTranscript: Bool = false, isIgnored: Bool = false,
                audioBytes: Int64? = nil, saved: JobState? = nil,
                currentKey: Result<String, TranscriptionProblem>? = nil,
                uploadInFlight: Bool = false, isBusy: Bool = false,
                held: TranscriptionStatus? = nil, retryRequested: Bool = false) {
        self.isUnfinished = isUnfinished
        self.hasTranscript = hasTranscript
        self.isIgnored = isIgnored
        self.audioBytes = audioBytes
        self.saved = saved
        self.currentKey = currentKey
        self.uploadInFlight = uploadInFlight
        self.isBusy = isBusy
        self.held = held
        self.retryRequested = retryRequested
    }
}

public enum TranscriptionStep: Sendable, Equatable {
    /// Busy: keep the current status.
    case leave
    /// Nothing to start.
    case show(TranscriptionStatus)
    /// prepareUpload, then a background upload.
    case upload(startOver: Bool)
    /// In flight: status uploading (keep a known percent).
    case awaitUpload
    /// JobRunner.run.
    case poll
    /// The transcript is stored: JobRunner.finish (DELETE, clear).
    case finish(JobState)
}

public enum TranscriptionPlan {
    /// First matching rule wins (step 14, section 4.2).
    public static func decide(_ facts: MeetingTranscriptionFacts) -> TranscriptionStep {
        if facts.isBusy { return .leave }
        if facts.hasTranscript {
            if let saved = facts.saved, saved.phase == .done || saved.phase == .deleting, saved.jobID != nil {
                return .finish(saved)
            }
            return .show(.done)
        }
        if facts.isUnfinished { return .show(.notNeeded) }
        guard let bytes = facts.audioBytes, bytes >= LibraryPending.minimumAudioBytes else {
            return .show(.notNeeded)
        }
        if facts.isIgnored { return .show(.notNeeded) }
        if facts.retryRequested, facts.saved?.phase == .failed { return .upload(startOver: true) }
        if let held = facts.held, case .failed = held, !facts.retryRequested { return .show(held) }
        guard let current = facts.currentKey else { return .show(.notNeeded) }
        let currentKey: String
        switch current {
        case .failure(let problem): return .show(.failed(problem))
        case .success(let key): currentKey = key
        }
        guard let saved = facts.saved else { return .upload(startOver: false) }
        if saved.phase == .deleting { return .poll }
        if saved.key != currentKey { return .upload(startOver: false) }
        switch saved.phase {
        case .submitting:
            return facts.uploadInFlight ? .awaitUpload : .upload(startOver: false)
        case .waiting, .done:
            return .poll
        case .failed:
            let problem = saved.failure.map { TranscriptionProblem($0) } ?? .unexpected
            return .show(.failed(problem))
        case .deleting:
            return .poll
        }
    }
}
