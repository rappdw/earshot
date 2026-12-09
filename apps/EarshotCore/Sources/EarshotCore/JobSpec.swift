import Foundation

/// One kind of earmark job the runner can drive.
public protocol JobSpec: Sendable {
    associatedtype Output: Sendable
    /// The request key for these inputs. Also refuses, before anything is
    /// saved or sent, what the client would refuse on the device.
    func requestKey() throws -> String
    func submit(using client: EarmarkClient) async throws -> AcceptedJob
    func fetch(_ id: JobID, using client: EarmarkClient) async throws -> Output
    /// A fetched result that still counts as a failure, else nil.
    func failure(for output: Output) -> JobFailure?
}

public struct TranscriptionJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let audio: URL
    public let options: TranscriptionOptions
    public let stagingDirectory: URL

    public init(audio: URL, options: TranscriptionOptions = TranscriptionOptions(), stagingDirectory: URL) {
        self.audio = audio
        self.options = options
        self.stagingDirectory = stagingDirectory
    }

    /// Whether the glossary is cut to fit.
    public var promptWasTrimmed: Bool { InitialPrompt.trim(options.initialPrompt).wasTrimmed }

    public func requestKey() throws -> String {
        let language = try WhisperLanguage.normalize(options.language)
        let identity = try AudioIdentity(of: audio)
        if identity.size == 0 { throw EarmarkRequestError.fileEmpty(field: "file") }
        return RequestKey.transcription(audio: identity,
                                        prompt: InitialPrompt.trim(options.initialPrompt).text,
                                        language: language)
    }

    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        try await client.submitTranscription(audio: audio, options: options,
                                             stagingDirectory: stagingDirectory).job
    }

    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript {
        try await client.transcript(id)
    }

    public func failure(for output: EarmarkTranscript) -> JobFailure? { nil }
}

/// A two-channel call sent to POST /v1/calls as one job.
public struct CallJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let near: URL
    public let far: URL
    public let options: CallOptions
    public let stagingDirectory: URL

    public init(near: URL, far: URL, options: CallOptions = CallOptions(), stagingDirectory: URL) {
        self.near = near
        self.far = far
        self.options = options
        self.stagingDirectory = stagingDirectory
    }

    /// Whether the glossary is cut to fit.
    public var promptWasTrimmed: Bool { InitialPrompt.trim(options.initialPrompt).wasTrimmed }

    public func requestKey() throws -> String {
        let language = try WhisperLanguage.normalize(options.language)
        let nearIdentity = try Self.identity(of: near, field: "near")
        let farIdentity = try Self.identity(of: far, field: "far")
        return RequestKey.call(near: nearIdentity, far: farIdentity,
                               prompt: InitialPrompt.trim(options.initialPrompt).text,
                               language: language, harmonize: options.harmonize ?? true)
    }

    private static func identity(of url: URL, field: String) throws -> AudioIdentity {
        let identity: AudioIdentity
        do { identity = try AudioIdentity(of: url) } catch { throw EarmarkRequestError.fileMissing(field: field) }
        if identity.size == 0 { throw EarmarkRequestError.fileEmpty(field: field) }
        return identity
    }

    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        try await client.submitCall(near: near, far: far, options: options,
                                    stagingDirectory: stagingDirectory).job
    }

    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript {
        try await client.callTranscript(id)
    }

    public func failure(for output: EarmarkTranscript) -> JobFailure? { nil }
}

public struct SummaryJob: JobSpec {
    public typealias Output = EarmarkSummary
    public let transcript: String
    public let instructions: String

    public init(transcript: String, instructions: String = SummaryInstructions.default) {
        self.transcript = transcript
        self.instructions = instructions
    }

    public func requestKey() throws -> String {
        if Self.isBlank(instructions) { throw EarmarkRequestError.emptyInstructions }
        let count = instructions.unicodeScalars.count
        if count > SummaryInstructions.maxCharacters {
            throw EarmarkRequestError.instructionsTooLong(characters: count,
                                                          limit: SummaryInstructions.maxCharacters)
        }
        if Self.isBlank(transcript) { throw EarmarkRequestError.emptyTranscript }
        return RequestKey.summary(transcript: transcript, instructions: instructions)
    }

    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        try await client.submitSummary(transcript: transcript, instructions: instructions)
    }

    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkSummary {
        try await client.summary(id)
    }

    public func failure(for output: EarmarkSummary) -> JobFailure? {
        Self.isBlank(output.text)
            ? JobFailure(reason: .emptySummary, detail: JobFailure.emptySummaryDetail) : nil
    }

    private static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy(InitialPrompt.isPythonWhitespace)
    }
}

/// A finished link job: its job view (title, source, duration) and its transcript.
public struct LinkResult: Sendable, Equatable {
    public let job: EarmarkJob
    public let transcript: EarmarkTranscript

    public init(job: EarmarkJob, transcript: EarmarkTranscript) {
        self.job = job
        self.transcript = transcript
    }
}

/// A link sent to POST /v1/links (contract section 19).
public struct LinkJob: JobSpec {
    public typealias Output = LinkResult
    public let link: LinkAddress
    public let options: LinkOptions

    public init(link: LinkAddress, options: LinkOptions = LinkOptions()) {
        self.link = link
        self.options = options
    }

    public func requestKey() throws -> String {
        let language = try WhisperLanguage.normalize(options.language)
        return RequestKey.link(url: link.text, prompt: InitialPrompt.trim(options.initialPrompt).text,
                               language: language)
    }

    public func submit(using client: EarmarkClient) async throws -> AcceptedJob {
        try await client.submitLink(link, options: options)
    }

    /// GET /v1/jobs/{id}, then GET /v1/jobs/{id}/transcript?format=json.
    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> LinkResult {
        let job = try await client.job(id)
        let transcript = try await client.transcript(id)
        return LinkResult(job: job, transcript: transcript)
    }

    public func failure(for output: LinkResult) -> JobFailure? { nil }
}
