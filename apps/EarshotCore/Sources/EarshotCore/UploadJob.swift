import Foundation

/// A job whose submit is one prepared body file, so it can go through a
/// background session.
public protocol UploadJobSpec: JobSpec {
    /// Stages the body under the spec's staging directory. Sends nothing.
    func prepareUpload(using client: EarmarkClient) async throws -> PreparedUpload
    /// Reads earmark's answer to that upload: the job, or the EarmarkError
    /// (token redacted) for any other answer.
    func acceptedJob(from response: HTTPResponse, using client: EarmarkClient) throws -> AcceptedJob
}

public struct PreparedUpload: Sendable, Equatable {
    /// POST, headers include Authorization, Content-Type, Content-Length; body .file(bodyURL).
    public let request: HTTPRequest
    public let bodyURL: URL
    public let contentLength: Int64

    public init(request: HTTPRequest, bodyURL: URL, contentLength: Int64) {
        self.request = request
        self.bodyURL = bodyURL
        self.contentLength = contentLength
    }
}

extension TranscriptionJob: UploadJobSpec {
    public func prepareUpload(using client: EarmarkClient) async throws -> PreparedUpload {
        let prepared = try await client.prepareTranscriptionUpload(
            audio: audio, options: options, stagingDirectory: stagingDirectory)
        return PreparedUpload(request: prepared.request, bodyURL: prepared.bodyURL,
                              contentLength: prepared.contentLength)
    }

    public func acceptedJob(from response: HTTPResponse, using client: EarmarkClient) throws -> AcceptedJob {
        try client.acceptedJob(from: response)
    }
}

public enum UploadPreparation: Sendable, Equatable {
    /// Send this body; `state` is the saved .submitting state.
    case upload(PreparedUpload, state: JobState)
    /// Nothing to upload: the saved state already has a job, a stored
    /// failure, or only its DELETE left. Call run() (or finish) instead.
    case noUploadNeeded(JobState)
}

public enum UploadResult: Sendable {
    case response(HTTPResponse)   // any status
    case noResponse(any Error)    // no answer arrived (offline, cancelled, force-quit)
}

public enum UploadRecord: Sendable, Equatable {
    /// Saved: phase .waiting with the job id and submittedAt. run() now polls.
    case accepted(JobState)
    /// Saved: phase .failed, reason .refused (413, 415, 422).
    case refused(JobFailure)
    /// Nothing saved; the state is still .submitting. 401, 5xx, any other
    /// status, an unreadable 2xx body, or no response.
    case notAccepted(EarmarkError)
    /// The saved state is not this upload's (none, another key, or past
    /// .submitting). Nothing saved. `orphan` is a job earmark accepted for
    /// this upload that the saved state does not hold: delete it.
    case superseded(orphan: JobID?)
}

extension JobRunner where Spec: UploadJobSpec {
    /// Mirrors the start of `run`, but stages the body and sends nothing. While
    /// a background upload for this job is in flight, the caller must not call
    /// `run`, which would upload again.
    public func prepareUpload(startOver: Bool = false) async throws -> UploadPreparation {
        try Task.checkCancellation()
        let key = try spec.requestKey()
        let saved = try store.load()

        let state: JobState
        if let saved, saved.key == key, !startOver {
            switch saved.phase {
            case .failed:
                if saved.failure != nil { return .noUploadNeeded(saved) }
                state = JobState(key: key, phase: .submitting, startedAt: stamp())
                try store.save(state)
            case .waiting, .done, .deleting:
                return .noUploadNeeded(saved)
            case .submitting:
                state = saved
            }
        } else {
            if let old = saved?.jobID {
                _ = try await deleteOnce(old)
            }
            state = JobState(key: key, phase: .submitting, startedAt: stamp())
            try store.save(state)
        }
        let prepared = try await spec.prepareUpload(using: client)
        return .upload(prepared, state: state)
    }

    /// Turns earmark's answer to a prepared upload into job state. Makes no
    /// network call.
    public func recordUpload(_ result: UploadResult) throws -> UploadRecord {
        var accepted: AcceptedJob?
        var error: EarmarkError?
        switch result {
        case .response(let response):
            do {
                accepted = try spec.acceptedJob(from: response, using: client)
            } catch let thrown as EarmarkError {
                error = thrown
            }
        case .noResponse(let cause):
            error = client.noResponseError(cause)
        }

        let saved = try store.load()
        guard let saved, (try? spec.requestKey()) == saved.key, saved.phase == .submitting else {
            let orphan = accepted?.jobID
            return .superseded(orphan: orphan != nil && orphan != saved?.jobID ? orphan : nil)
        }

        if let accepted {
            var state = saved
            state.phase = .waiting
            state.jobID = accepted.jobID
            state.submittedAt = stamp()
            try store.save(state)
            return .accepted(state)
        }
        guard let error else { throw JobRunnerError.notFinished(saved.phase) }
        if Self.isRefusal(error) {
            let failure = JobFailure(reason: .refused, detail: error.detail, status: error.status)
            let state = JobState(key: saved.key, phase: .failed, startedAt: saved.startedAt,
                                 resubmits: saved.resubmits, failure: failure)
            try store.save(state)
            return .refused(failure)
        }
        return .notAccepted(error)
    }
}
