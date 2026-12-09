import Foundation

/// A job id as earmark issues it. Checked before it goes into a URL path.
public struct JobID: Sendable, Hashable, Codable, CustomStringConvertible {
    public let rawValue: String

    /// nil unless 1...128 scalars, each ASCII letter, digit, "-" or "_".
    public init?(_ raw: String) {
        let scalars = raw.unicodeScalars
        guard (1...128).contains(scalars.count), scalars.allSatisfy({
            switch $0.value {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x5F: return true
            default: return false
            }
        }) else { return nil }
        self.rawValue = raw
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let id = JobID(raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "not a valid job id"))
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public enum JobStatus: Sendable, Hashable, Codable {
    case queued, running, done, failed, skipped
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "queued": self = .queued
        case "running": self = .running
        case "done": self = .done
        case "failed": self = .failed
        case "skipped": self = .skipped
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .queued: return "queued"
        case .running: return "running"
        case .done: return "done"
        case .failed: return "failed"
        case .skipped: return "skipped"
        case .unknown(let s): return s
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .done, .failed, .skipped: return true
        default: return false
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum JobKind: Sendable, Hashable, Codable {
    case transcription, summary, call
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "transcription": self = .transcription
        case "summary": self = .summary
        case "call": self = .call
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .transcription: return "transcription"
        case .summary: return "summary"
        case .call: return "call"
        case .unknown(let s): return s
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Parses an ISO 8601 timestamp with or without fractional seconds. nil when
/// it cannot be read. A formatter is made per call (they are not Sendable).
func parseEarmarkDate(_ text: String?) -> Date? {
    guard let text else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: text) { return date }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: text)
}

/// The 202 answer to a submit: {"job_id", "status"}.
public struct AcceptedJob: Sendable, Equatable, Decodable {
    public let jobID: JobID
    public let status: JobStatus?

    public init(jobID: JobID, status: JobStatus? = nil) {
        self.jobID = jobID
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case jobID = "job_id", status }
}

/// GET /v1/jobs/{id} and the DELETE answer (contract section 5).
public struct EarmarkJob: Sendable, Equatable, Decodable {
    public let jobID: JobID
    public let kind: JobKind?
    public let status: JobStatus
    public let stage: String?
    public let error: String?
    public let createdAt: Date?
    public let updatedAt: Date?
    public let language: String?
    public let durationSeconds: Double?
    public let purgedAt: Date?
    public let isPurged: Bool
    /// "source": "apple_podcasts", "youtube", "url" or a later value on a link job;
    /// nil on an upload, a call and a summary, and when absent or not a string. Raw.
    public let source: String?
    /// "title": a link job's title, untrusted third-party text, raw. nil when absent,
    /// null or not a string.
    public let title: String?

    public init(jobID: JobID, kind: JobKind? = nil, status: JobStatus, stage: String? = nil,
                error: String? = nil, createdAt: Date? = nil, updatedAt: Date? = nil,
                language: String? = nil, durationSeconds: Double? = nil,
                purgedAt: Date? = nil, isPurged: Bool = false,
                source: String? = nil, title: String? = nil) {
        self.jobID = jobID
        self.kind = kind
        self.status = status
        self.stage = stage
        self.error = error
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.language = language
        self.durationSeconds = durationSeconds
        self.purgedAt = purgedAt
        self.isPurged = isPurged
        self.source = source
        self.title = title
    }

    private enum CodingKeys: String, CodingKey {
        case jobID = "job_id", kind, status, stage, error
        case createdAt = "created_at", updatedAt = "updated_at"
        case language, durationSeconds = "duration_s", purgedAt = "purged_at"
        case source, title
    }


    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobID = try c.decode(JobID.self, forKey: .jobID)
        kind = try c.decodeIfPresent(JobKind.self, forKey: .kind)
        status = try c.decode(JobStatus.self, forKey: .status)
        stage = try c.decodeIfPresent(String.self, forKey: .stage)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        createdAt = parseEarmarkDate(try c.decodeIfPresent(String.self, forKey: .createdAt))
        updatedAt = parseEarmarkDate(try c.decodeIfPresent(String.self, forKey: .updatedAt))
        language = try c.decodeIfPresent(String.self, forKey: .language)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        let purged = try c.decodeIfPresent(String.self, forKey: .purgedAt)
        purgedAt = parseEarmarkDate(purged)
        isPurged = purged != nil
        // Lenient: a wrong type never makes the job view unreadable.
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil
    }
}

/// GET /v1/jobs/{id}/transcript?format=json (contract section 6).
public struct EarmarkTranscript: Sendable, Equatable, Decodable {
    public struct Segment: Sendable, Equatable, Decodable {
        public let start: Double
        public let end: Double
        public let text: String
        /// "near" or "far" on a call; nil on a transcription. Raw and untrusted.
        public let channel: String?

        public init(start: Double, end: Double, text: String, channel: String? = nil) {
            self.start = start
            self.end = end
            self.text = text
            self.channel = channel
        }
    }

    public let jobID: JobID?
    public let language: String?
    public let durationSeconds: Double?
    public let segments: [Segment]
    public let warnings: [String]
    /// A call's "channels" block; nil when absent (every transcription).
    public let channels: CallChannels?
    /// A call's "harmonize" block; nil when absent.
    public let harmonize: HarmonizeReport?

    public init(jobID: JobID? = nil, language: String? = nil, durationSeconds: Double? = nil,
                segments: [Segment], warnings: [String] = [],
                channels: CallChannels? = nil, harmonize: HarmonizeReport? = nil) {
        self.jobID = jobID
        self.language = language
        self.durationSeconds = durationSeconds
        self.segments = segments
        self.warnings = warnings
        self.channels = channels
        self.harmonize = harmonize
    }

    private enum CodingKeys: String, CodingKey {
        case jobID = "job_id", language, durationSeconds = "duration_s", segments, warnings
        case channels, harmonize
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobID = try c.decodeIfPresent(JobID.self, forKey: .jobID)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        segments = try c.decode([Segment].self, forKey: .segments)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        channels = try c.decodeIfPresent(CallChannels.self, forKey: .channels)
        harmonize = try c.decodeIfPresent(HarmonizeReport.self, forKey: .harmonize)
    }
}

public enum CallChannelStatus: Sendable, Hashable, Decodable {
    case transcribed, skipped
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "transcribed": self = .transcribed
        case "skipped": self = .skipped
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .transcribed: return "transcribed"
        case .skipped: return "skipped"
        case .unknown(let s): return s
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }
}

/// One entry of a call transcript's "channels" block (contract section 15).
public struct CallChannelReport: Sendable, Equatable, Decodable {
    public let status: CallChannelStatus
    /// Untrusted.
    public let reason: String?
    public let language: String?
    public let durationSeconds: Double?
    public let peakDBFS: Double?

    public init(status: CallChannelStatus, reason: String? = nil, language: String? = nil,
                durationSeconds: Double? = nil, peakDBFS: Double? = nil) {
        self.status = status
        self.reason = reason
        self.language = language
        self.durationSeconds = durationSeconds
        self.peakDBFS = peakDBFS
    }

    private enum CodingKeys: String, CodingKey {
        case status, reason, language, durationSeconds = "duration_s", peakDBFS = "peak_dbfs"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decode(CallChannelStatus.self, forKey: .status)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        peakDBFS = try c.decodeIfPresent(Double.self, forKey: .peakDBFS)
    }
}

/// A call transcript's "channels" block. Read by name, never iterated.
public struct CallChannels: Sendable, Equatable, Decodable {
    public let near: CallChannelReport?
    public let far: CallChannelReport?

    public init(near: CallChannelReport?, far: CallChannelReport?) {
        self.near = near
        self.far = far
    }

    private enum CodingKeys: String, CodingKey { case near, far }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        near = try c.decodeIfPresent(CallChannelReport.self, forKey: .near)
        far = try c.decodeIfPresent(CallChannelReport.self, forKey: .far)
    }

    public subscript(channel: MeetingChannel) -> CallChannelReport? {
        switch channel {
        case .near: return near
        case .far: return far
        }
    }
}

public struct HarmonizeReport: Sendable, Equatable, Decodable {
    public let enabled: Bool?
    public let dropped: Int?

    public init(enabled: Bool?, dropped: Int?) {
        self.enabled = enabled
        self.dropped = dropped
    }

    private enum CodingKeys: String, CodingKey { case enabled, dropped }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        dropped = try c.decodeIfPresent(Int.self, forKey: .dropped)
    }
}

/// GET /v1/jobs/{id}/summary (contract section 7).
public struct EarmarkSummary: Sendable, Equatable, Decodable {
    public let jobID: JobID?
    public let model: String?
    /// Verbatim, untrusted Markdown; never trimmed.
    public let text: String
    public let warnings: [String]

    public init(jobID: JobID? = nil, model: String? = nil, text: String, warnings: [String] = []) {
        self.jobID = jobID
        self.model = model
        self.text = text
        self.warnings = warnings
    }

    private enum CodingKeys: String, CodingKey { case jobID = "job_id", model, text, warnings }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobID = try c.decodeIfPresent(JobID.self, forKey: .jobID)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        text = try c.decode(String.self, forKey: .text)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
    }
}
