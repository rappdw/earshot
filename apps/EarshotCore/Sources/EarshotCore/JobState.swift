import Foundation

public enum JobPhase: String, Sendable, Codable, CaseIterable {
    case submitting  // no job id yet: the request is being sent (or its answer was lost)
    case waiting     // earmark accepted the job; polling
    case done        // earmark said done; the result is being fetched, or the caller is storing it
    case deleting    // the caller stored the result; only the DELETE is left
    case failed      // ended without a result; no job id
}

public struct JobFailure: Error, Sendable, Equatable, Codable {
    public enum Reason: String, Sendable, Codable, CaseIterable {
        case failed        // the job's status is failed
        case skipped       // the job's status is skipped
        case refused       // the submit answered 413, 415 or 422, or 503 summaries not configured
        case lost          // 404/410 again after maxResubmits resubmissions
        case emptySummary  // a done summary job whose text is blank
    }

    public static let lostDetail = "earmark no longer has the job"
    public static let emptySummaryDetail = "earmark returned an empty summary"

    public let reason: Reason
    /// earmark's text, verbatim and untrusted, or a fixed text for .lost and .emptySummary.
    public let detail: String
    /// The HTTP status, for .refused only.
    public let status: Int?

    public init(reason: Reason, detail: String, status: Int? = nil) {
        self.reason = reason
        self.detail = detail
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case reason, detail, status }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reason = try c.decode(Reason.self, forKey: .reason)
        detail = try c.decode(String.self, forKey: .detail)
        status = try c.decodeIfPresent(Int.self, forKey: .status)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(reason, forKey: .reason)
        try c.encode(detail, forKey: .detail)
        try c.encodeIfPresent(status, forKey: .status)
    }

    /// The reason the summary screen shows.
    public var summaryFailure: SummaryFailure {
        switch reason {
        case .failed, .skipped:
            return SummaryFailure(reason: SummaryFailureReason.classify(jobError: detail), detail: detail)
        case .refused:
            let error: EarmarkError
            if status == 503 {
                error = EarmarkError(status: 503, detail: detail, reason: .summariesNotConfigured)
            } else {
                error = EarmarkError(status: status, detail: detail)
            }
            return SummaryFailure(submitError: error)
                ?? SummaryFailure(reason: .other, detail: detail)
        case .lost, .emptySummary:
            return SummaryFailure(reason: .other, detail: detail)
        }
    }
}

public struct JobState: Sendable, Equatable, Codable {
    public var key: String
    public var phase: JobPhase
    public var jobID: JobID?
    public var startedAt: Date?
    public var submittedAt: Date?
    public var resubmits: Int
    public var failure: JobFailure?

    public init(key: String, phase: JobPhase, jobID: JobID? = nil, startedAt: Date? = nil,
                submittedAt: Date? = nil, resubmits: Int = 0, failure: JobFailure? = nil) {
        self.key = key
        self.phase = phase
        self.jobID = jobID
        self.startedAt = startedAt
        self.submittedAt = submittedAt
        self.resubmits = resubmits
        self.failure = failure
    }

    private enum CodingKeys: String, CodingKey {
        case key, phase
        case jobID = "job_id"
        case startedAt = "started_at"
        case submittedAt = "submitted_at"
        case resubmits, failure
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func invalid(_ message: String) -> DecodingError {
            DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: message))
        }
        let key = try c.decode(String.self, forKey: .key)
        if key.isEmpty { throw invalid("empty key") }
        let jobID = try c.decodeIfPresent(JobID.self, forKey: .jobID)
        let phase: JobPhase
        if let raw = try c.decodeIfPresent(String.self, forKey: .phase) {
            guard let parsed = JobPhase(rawValue: raw) else { throw invalid("unknown phase") }
            phase = parsed
        } else if jobID != nil {
            phase = .waiting
        } else {
            throw invalid("no phase and no job id")
        }
        let failure = try c.decodeIfPresent(JobFailure.self, forKey: .failure)
        let resubmits = try c.decodeIfPresent(Int.self, forKey: .resubmits) ?? 0
        if resubmits < 0 { throw invalid("negative resubmits") }
        switch phase {
        case .waiting, .done, .deleting:
            if jobID == nil { throw invalid("phase needs a job id") }
        case .submitting, .failed:
            if jobID != nil { throw invalid("phase must not have a job id") }
        }
        if phase == .failed {
            if failure == nil { throw invalid("failed needs a failure") }
        } else if failure != nil {
            throw invalid("only failed has a failure")
        }
        self.key = key
        self.phase = phase
        self.jobID = jobID
        self.startedAt = parseEarmarkDate(try c.decodeIfPresent(String.self, forKey: .startedAt))
        self.submittedAt = parseEarmarkDate(try c.decodeIfPresent(String.self, forKey: .submittedAt))
        self.resubmits = resubmits
        self.failure = failure
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(phase, forKey: .phase)
        try c.encodeIfPresent(jobID, forKey: .jobID)
        try c.encodeIfPresent(startedAt.map(Self.format), forKey: .startedAt)
        try c.encodeIfPresent(submittedAt.map(Self.format), forKey: .submittedAt)
        try c.encode(resubmits, forKey: .resubmits)
        try c.encodeIfPresent(failure, forKey: .failure)
    }

    private static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return formatter.string(from: date)
    }
}
