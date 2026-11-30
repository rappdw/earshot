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
