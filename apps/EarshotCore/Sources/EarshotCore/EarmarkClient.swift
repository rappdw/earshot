import Foundation

public struct TranscriptionOptions: Sendable, Equatable {
    /// The raw glossary; trimmed by the client.
    public var initialPrompt: String?
    /// Any case; blank means detect.
    public var language: String?
    /// Name sent in the form; default is the audio's last path component.
    public var filename: String?

    public init(initialPrompt: String? = nil, language: String? = nil, filename: String? = nil) {
        self.initialPrompt = initialPrompt
        self.language = language
        self.filename = filename
    }
}

public struct PreparedTranscriptionUpload: Sendable, Equatable {
    /// POST, body `.file(bodyURL)`, headers set.
    public let request: HTTPRequest
    /// The staged multipart body; the caller deletes it.
    public let bodyURL: URL
    /// Equals the Content-Length header and the file size.
    public let contentLength: Int64
    /// What `initial_prompt` carries; nil when the field is left out.
    public let initialPrompt: String?
    /// What `language` carries (lowercased); nil when left out.
    public let language: String?
    public let promptWasTrimmed: Bool
}

public struct TranscriptionSubmission: Sendable, Equatable {
    public let job: AcceptedJob
    public let promptWasTrimmed: Bool
}

/// Talks to earmark through an `HTTPTransport`. No polling, no retrying.
public struct EarmarkClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                             CustomReflectable {
    public static let requestTimeout: TimeInterval = 60
    public static let uploadTimeout: TimeInterval = 600

    public let endpoint: EarmarkEndpoint
    private let token: EarmarkToken
    private let transport: any HTTPTransport

    public init(endpoint: EarmarkEndpoint, token: EarmarkToken, transport: any HTTPTransport) {
        self.endpoint = endpoint
        self.token = token
        self.transport = transport
    }

    public var description: String { "EarmarkClient(\(endpoint))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [(label: "endpoint", value: endpoint.description)]) }

    // MARK: Submit

    public func prepareTranscriptionUpload(
        audio: URL, options: TranscriptionOptions = TranscriptionOptions(),
        stagingDirectory: URL, boundary: String = MultipartForm.makeBoundary()
    ) async throws -> PreparedTranscriptionUpload {
        try Task.checkCancellation()
        let language = try WhisperLanguage.normalize(options.language)
        let trimmed = InitialPrompt.trim(options.initialPrompt)

        guard let attributes = try? FileManager.default.attributesOfItem(atPath: audio.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value
        else { throw EarmarkRequestError.fileMissing(field: "file") }
        if size == 0 { throw EarmarkRequestError.fileEmpty(field: "file") }

        var form = try MultipartForm(boundary: boundary)
        var promptText: String?
        if let text = trimmed.text, !text.isEmpty {
            promptText = text
            form.append(.text(name: "initial_prompt", value: text))
        }
        if let language { form.append(.text(name: "language", value: language)) }
        form.append(.file(name: "file",
                          filename: options.filename ?? audio.lastPathComponent,
                          contentType: Self.contentType(for: audio),
                          url: audio))

        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        } catch {
            throw EarmarkRequestError.stagingFailed("could not create the staging directory")
        }
        let bodyURL = stagingDirectory.appendingPathComponent("earmark-upload-\(UUID().uuidString).multipart")
        let length = try await form.write(to: bodyURL)

        var headers = baseHeaders()
        headers["Content-Type"] = form.contentType
        headers["Content-Length"] = String(length)
        let request = HTTPRequest(method: .post, url: endpoint.url(path: "/v1/transcriptions"),
                                  headers: headers, body: .file(bodyURL),
                                  timeout: Self.uploadTimeout)
        return PreparedTranscriptionUpload(request: request, bodyURL: bodyURL, contentLength: length,
                                           initialPrompt: promptText, language: language,
                                           promptWasTrimmed: trimmed.wasTrimmed)
    }

    /// Reads a submit answer, for a caller that sent the prepared request itself.
    public func acceptedJob(from response: HTTPResponse) throws -> AcceptedJob {
        try decode(AcceptedJob.self, from: response, accepted: [200, 201, 202],
                   route: "POST /v1/transcriptions")
    }

    public func submitTranscription(
        audio: URL, options: TranscriptionOptions = TranscriptionOptions(),
        stagingDirectory: URL
    ) async throws -> TranscriptionSubmission {
        let prepared = try await prepareTranscriptionUpload(
            audio: audio, options: options, stagingDirectory: stagingDirectory)
        defer { try? FileManager.default.removeItem(at: prepared.bodyURL) }
        let response = try await send(prepared.request)
        let job = try acceptedJob(from: response)
        return TranscriptionSubmission(job: job, promptWasTrimmed: prepared.promptWasTrimmed)
    }

    // MARK: Jobs

    public func job(_ id: JobID) async throws -> EarmarkJob {
        let response = try await send(request(.get, "/v1/jobs/\(id.rawValue)"))
        return try decode(EarmarkJob.self, from: response, accepted: [200], route: "GET /v1/jobs/{id}")
    }

    public func transcript(_ id: JobID) async throws -> EarmarkTranscript {
        let response = try await send(request(.get, "/v1/jobs/\(id.rawValue)/transcript",
                                              query: [URLQueryItem(name: "format", value: "json")]))
        return try decode(EarmarkTranscript.self, from: response, accepted: [200],
                          route: "GET /v1/jobs/{id}/transcript")
    }

    /// nil when earmark answered 202 or 204 with an empty body.
    @discardableResult
    public func deleteJob(_ id: JobID) async throws -> EarmarkJob? {
        let response = try await send(request(.delete, "/v1/jobs/\(id.rawValue)"))
        guard [200, 202, 204].contains(response.status) else { throw httpError(response) }
        if response.status != 200 && response.body.isEmpty { return nil }
        return try decode(EarmarkJob.self, from: response, accepted: [200, 202, 204],
                          route: "DELETE /v1/jobs/{id}")
    }

    // MARK: Summaries

    /// POST /v1/summaries. Refuses on the device, before sending, with
    /// EarmarkRequestError: .emptyInstructions, .instructionsTooLong, .emptyTranscript.
    public func submitSummary(transcript: String,
                              instructions: String = SummaryInstructions.default) async throws -> AcceptedJob {
        try Task.checkCancellation()
        if Self.isBlank(instructions) { throw EarmarkRequestError.emptyInstructions }
        let count = instructions.unicodeScalars.count
        if count > SummaryInstructions.maxCharacters {
            throw EarmarkRequestError.instructionsTooLong(characters: count,
                                                          limit: SummaryInstructions.maxCharacters)
        }
        if Self.isBlank(transcript) { throw EarmarkRequestError.emptyTranscript }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(SummaryRequestBody(transcript: transcript, instructions: instructions))
        } catch {
            throw EarmarkRequestError.invalidForm("the summary request could not be encoded")
        }
        var headers = baseHeaders()
        headers["Content-Type"] = "application/json"
        let request = HTTPRequest(method: .post, url: endpoint.url(path: "/v1/summaries"),
                                  headers: headers, body: .bytes(data), timeout: Self.requestTimeout)
        let response = try await send(request)
        if response.status == 503 {
            let error = httpError(response)
            if SummaryFailureReason.containsUTF8(error.detail, "summaries are not configured") {
                throw EarmarkError(status: 503, detail: error.detail, reason: .summariesNotConfigured)
            }
            throw error
        }
        return try decode(AcceptedJob.self, from: response, accepted: [200, 201, 202],
                          route: "POST /v1/summaries")
    }

    public func summary(_ id: JobID) async throws -> EarmarkSummary {
        let response = try await send(request(.get, "/v1/jobs/\(id.rawValue)/summary"))
        return try decode(EarmarkSummary.self, from: response, accepted: [200],
                          route: "GET /v1/jobs/{id}/summary")
    }

    // MARK: Internals

    private struct SummaryRequestBody: Encodable {
        let transcript: String
        let instructions: String
    }

    private static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy(InitialPrompt.isPythonWhitespace)
    }

    private func baseHeaders() -> HTTPHeaders {
        var headers = HTTPHeaders()
        token.withSecret { headers["Authorization"] = "Bearer \($0)" }
        headers["Accept"] = "application/json"
        return headers
    }

    private func request(_ method: HTTPMethod, _ path: String, query: [URLQueryItem] = []) -> HTTPRequest {
        HTTPRequest(method: method, url: endpoint.url(path: path, query: query),
                    headers: baseHeaders(), timeout: Self.requestTimeout)
    }

    private func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try Task.checkCancellation()
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as EarmarkError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw EarmarkError(noResponse: error, redacting: [token.value])
        }
    }

    private func httpError(_ response: HTTPResponse) -> EarmarkError {
        EarmarkError(response: response, redacting: [token.value])
    }

    private func decode<T: Decodable>(_ type: T.Type, from response: HTTPResponse,
                                      accepted: Set<Int>, route: String) throws -> T {
        guard accepted.contains(response.status) else { throw httpError(response) }
        do {
            return try JSONDecoder().decode(T.self, from: response.body)
        } catch {
            throw EarmarkError.unexpectedResponse(response, route: route)
        }
    }

    private static func contentType(for audio: URL) -> String {
        switch audio.pathExtension.lowercased() {
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        case "m4a": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        default: return "application/octet-stream"
        }
    }
}
