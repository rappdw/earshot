import Foundation

public struct JobRunnerPolicy: Sendable, Equatable {
    /// Seconds between polls.
    public var pollInterval: TimeInterval
    /// Consecutive transient failures of GET job and GET result that are retried.
    public var maxPollRetries: Int
    /// Consecutive transient failures of one submit or DELETE that are retried.
    public var maxRequestRetries: Int
    /// 404 or 410 resubmissions before the job counts as lost.
    public var maxResubmits: Int
    /// The most a Retry-After may stretch one wait.
    public var maxRetryAfter: TimeInterval

    public init(pollInterval: TimeInterval = 10, maxPollRetries: Int = 30, maxRequestRetries: Int = 2,
                maxResubmits: Int = 3, maxRetryAfter: TimeInterval = 60) {
        self.pollInterval = pollInterval
        self.maxPollRetries = maxPollRetries
        self.maxRequestRetries = maxRequestRetries
        self.maxResubmits = maxResubmits
        self.maxRetryAfter = maxRetryAfter
    }
}

public struct JobProgress: Sendable, Equatable {
    public let phase: JobPhase
    public let jobID: JobID?
    /// The last status earmark reported in this run.
    public let status: JobStatus?
    /// Informational and untrusted.
    public let stage: String?
    /// Seconds since the state's start, never negative.
    public let elapsed: TimeInterval
    /// Consecutive transient failures so far; 0 when the last request succeeded.
    public let retries: Int
    /// The transient failure about to be retried, else nil.
    public let retrying: EarmarkError?
    public let resubmits: Int

    public init(phase: JobPhase, jobID: JobID?, status: JobStatus?, stage: String?, elapsed: TimeInterval,
                retries: Int, retrying: EarmarkError?, resubmits: Int) {
        self.phase = phase
        self.jobID = jobID
        self.status = status
        self.stage = stage
        self.elapsed = elapsed
        self.retries = retries
        self.retrying = retrying
        self.resubmits = resubmits
    }
}

public enum DeleteReport: Sendable, Equatable {
    case deleted              // 200, 202 or 204
    case alreadyGone          // 404 or 410
    case failed(EarmarkError) // any other answer, or transient failures past the limit
}

public enum JobOutcome<Value: Sendable>: Sendable {
    /// The result. The state (also saved) is in phase .done. Store the result,
    /// then call finish(_:) with this state.
    case finished(Value, JobState)
    /// Ended without a result; the saved state is .failed with no job id.
    /// cleanup is the best-effort DELETE of the failed job, nil when there was
    /// no job to delete.
    case failed(JobFailure, cleanup: DeleteReport?)
    /// The saved state was .deleting: only the DELETE was left, and it ran.
    case cleanedUp(DeleteReport)
}
extension JobOutcome: Equatable where Value: Equatable {}

public enum JobRunnerError: Error, Sendable, Equatable {
    case notFinished(JobPhase)   // finish(_:) on a state that is not done or deleting
}

public struct JobRunner<Spec: JobSpec>: Sendable {
    public let spec: Spec
    public let policy: JobRunnerPolicy
    // Internal, not private: the upload hooks in UploadJob.swift use them.
    let client: EarmarkClient
    private let clock: any Clock
    let store: any JobStateStore

    public init(spec: Spec, client: EarmarkClient, clock: any Clock, store: any JobStateStore,
                policy: JobRunnerPolicy = JobRunnerPolicy()) {
        self.spec = spec
        self.client = client
        self.clock = clock
        self.store = store
        self.policy = policy
    }

    /// No response, 502, 504, and 503 other than summaries-not-configured.
    public static func isTransient(_ error: EarmarkError) -> Bool {
        if error.reason == .noResponse { return true }
        if error.reason == .summariesNotConfigured { return false }
        return error.status == 502 || error.status == 503 || error.status == 504
    }

    /// max(policy.pollInterval, min(error.retryAfter ?? 0, policy.maxRetryAfter)).
    public func retryDelay(after error: EarmarkError) -> TimeInterval {
        max(policy.pollInterval, min(error.retryAfter ?? 0, policy.maxRetryAfter))
    }

    private static func isLost(_ error: EarmarkError) -> Bool {
        error.reason == .notFound || error.reason == .gone
    }

    static func isRefusal(_ error: EarmarkError) -> Bool {
        error.reason == .summariesNotConfigured
            || error.status == 413 || error.status == 415 || error.status == 422
    }

    func stamp() -> Date {
        Date(timeIntervalSince1970: clock.now().timeIntervalSince1970.rounded(.down))
    }

    // MARK: run

    public func run(startOver: Bool = false,
                    progress: @escaping @Sendable (JobProgress) -> Void = { _ in }) async throws -> JobOutcome<Spec.Output> {
        try Task.checkCancellation()
        let key = try spec.requestKey()
        let runStart = clock.now()
        let saved = try store.load()

        var state: JobState
        if let saved, saved.key == key, !startOver {
            switch saved.phase {
            case .failed:
                if let failure = saved.failure { return .failed(failure, cleanup: nil) }
                state = JobState(key: key, phase: .submitting, startedAt: stamp())
                try store.save(state)
            case .deleting:
                guard let id = saved.jobID else { throw JobRunnerError.notFinished(saved.phase) }
                let report = try await deleteRemote(id, state: saved, runStart: runStart, progress: progress)
                try store.clear()
                return .cleanedUp(report)
            case .submitting, .waiting, .done:
                state = saved
            }
        } else {
            if let old = saved?.jobID {
                _ = try await deleteOnce(old)
            }
            state = JobState(key: key, phase: .submitting, startedAt: stamp())
            try store.save(state)
        }

        var retries = 0
        var status: JobStatus?
        var stage: String?

        func elapsed() -> TimeInterval {
            let start = state.startedAt ?? state.submittedAt ?? runStart
            return max(0, clock.now().timeIntervalSince(start))
        }
        func report(retrying: EarmarkError? = nil) {
            progress(JobProgress(phase: state.phase, jobID: state.jobID, status: status, stage: stage,
                                 elapsed: elapsed(), retries: retries, retrying: retrying,
                                 resubmits: state.resubmits))
        }
        /// Counts a transient failure: throws it past `limit`, else reports and waits.
        func backOff(_ error: EarmarkError, limit: Int) async throws {
            retries += 1
            if retries > limit { throw error }
            report(retrying: error)
            try await clock.sleep(seconds: retryDelay(after: error))
        }
        func fail(_ failure: JobFailure, cleanup: DeleteReport?) throws -> JobOutcome<Spec.Output> {
            state = JobState(key: state.key, phase: .failed, startedAt: state.startedAt,
                             resubmits: state.resubmits, failure: failure)
            try store.save(state)
            return .failed(failure, cleanup: cleanup)
        }
        func endJob(_ failure: JobFailure, id: JobID) async throws -> JobOutcome<Spec.Output> {
            let cleanup = try await deleteOnce(id)
            return try fail(failure, cleanup: cleanup)
        }
        /// nil when the job was reset to submitting; the outcome when it is lost.
        func resubmit() throws -> JobOutcome<Spec.Output>? {
            retries = 0
            if state.resubmits >= policy.maxResubmits {
                return try fail(JobFailure(reason: .lost, detail: JobFailure.lostDetail), cleanup: nil)
            }
            state.phase = .submitting
            state.jobID = nil
            state.submittedAt = nil
            state.resubmits += 1
            status = nil
            stage = nil
            try store.save(state)
            return nil
        }

        while true {
            switch state.phase {
            case .submitting:
                report()
                let accepted: AcceptedJob
                do {
                    accepted = try await spec.submit(using: client)
                } catch let error as EarmarkError {
                    if Self.isTransient(error) {
                        try await backOff(error, limit: policy.maxRequestRetries)
                        continue
                    }
                    if Self.isRefusal(error) {
                        return try fail(JobFailure(reason: .refused, detail: error.detail, status: error.status),
                                        cleanup: nil)
                    }
                    throw error
                }
                retries = 0
                state.phase = .waiting
                state.jobID = accepted.jobID
                state.submittedAt = stamp()
                try store.save(state)
                status = accepted.status
                report()

            case .waiting:
                guard let id = state.jobID else { throw JobRunnerError.notFinished(state.phase) }
                let job: EarmarkJob
                do {
                    job = try await client.job(id)
                } catch let error as EarmarkError {
                    if Self.isTransient(error) {
                        try await backOff(error, limit: policy.maxPollRetries)
                        continue
                    }
                    if Self.isLost(error) {
                        if let outcome = try resubmit() { return outcome }
                        continue
                    }
                    throw error
                }
                retries = 0
                status = job.status
                stage = job.stage
                report()
                switch job.status {
                case .done:
                    state.phase = .done
                    try store.save(state)
                case .failed, .skipped:
                    let reason: JobFailure.Reason = job.status == .failed ? .failed : .skipped
                    return try await endJob(JobFailure(reason: reason, detail: job.error ?? job.status.rawValue),
                                            id: id)
                default:
                    try await clock.sleep(seconds: policy.pollInterval)
                }

            case .done:
                guard let id = state.jobID else { throw JobRunnerError.notFinished(state.phase) }
                report()
                let output: Spec.Output
                do {
                    output = try await spec.fetch(id, using: client)
                } catch let error as EarmarkError {
                    if Self.isTransient(error) {
                        try await backOff(error, limit: policy.maxPollRetries)
                        continue
                    }
                    if Self.isLost(error) {
                        if let outcome = try resubmit() { return outcome }
                        continue
                    }
                    throw error
                }
                retries = 0
                if let failure = spec.failure(for: output) {
                    return try await endJob(failure, id: id)
                }
                return .finished(output, state)

            case .deleting, .failed:
                throw JobRunnerError.notFinished(state.phase)
            }
        }
    }

    // MARK: finish

    /// After the caller stored the result: saves .deleting, deletes the job on
    /// earmark, clears the store. A failed DELETE is reported, not thrown.
    public func finish(_ state: JobState,
                       progress: @escaping @Sendable (JobProgress) -> Void = { _ in }) async throws -> DeleteReport {
        guard state.phase == .done || state.phase == .deleting, let id = state.jobID else {
            throw JobRunnerError.notFinished(state.phase)
        }
        let runStart = clock.now()
        var state = state
        if state.phase == .done {
            state.phase = .deleting
            try store.save(state)
        }
        let report = try await deleteRemote(id, state: state, runStart: runStart, progress: progress)
        try store.clear()
        return report
    }

    // MARK: DELETE

    /// One DELETE, no retry. Only CancellationError is thrown.
    func deleteOnce(_ id: JobID) async throws -> DeleteReport {
        do {
            try await client.deleteJob(id)
            return .deleted
        } catch let error as EarmarkError {
            return Self.isLost(error) ? .alreadyGone : .failed(error)
        }
    }

    /// The DELETE of a state in .deleting, retrying transient failures.
    private func deleteRemote(_ id: JobID, state: JobState, runStart: Date,
                              progress: @Sendable (JobProgress) -> Void) async throws -> DeleteReport {
        var retries = 0
        func report(retrying: EarmarkError?) {
            let start = state.startedAt ?? state.submittedAt ?? runStart
            progress(JobProgress(phase: .deleting, jobID: id, status: nil, stage: nil,
                                 elapsed: max(0, clock.now().timeIntervalSince(start)),
                                 retries: retries, retrying: retrying, resubmits: state.resubmits))
        }
        report(retrying: nil)
        while true {
            do {
                try await client.deleteJob(id)
                return .deleted
            } catch let error as EarmarkError {
                if Self.isLost(error) { return .alreadyGone }
                guard Self.isTransient(error) else { return .failed(error) }
                retries += 1
                if retries > policy.maxRequestRetries { return .failed(error) }
                report(retrying: error)
                try await clock.sleep(seconds: retryDelay(after: error))
            }
        }
    }
}
