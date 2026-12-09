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

    /// The error for a request that got no answer, with the token redacted.
    func noResponseError(_ error: any Error) -> EarmarkError {
        EarmarkError(noResponse: error, redacting: [token.value])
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

// MARK: Two-channel calls (contract sections 13, 15 and 16)

public struct CallOptions: Sendable, Equatable {
    /// The raw glossary; trimmed by the client.
    public var initialPrompt: String?
    /// Any case; blank means detect.
    public var language: String?
    /// nil leaves the field out (earmark's default, on); true and false send "true" and "false".
    public var harmonize: Bool?

    public init(initialPrompt: String? = nil, language: String? = nil, harmonize: Bool? = nil) {
        self.initialPrompt = initialPrompt
        self.language = language
        self.harmonize = harmonize
    }
}

public struct PreparedCallUpload: Sendable, Equatable {
    /// POST /v1/calls, body `.file(bodyURL)`, headers set.
    public let request: HTTPRequest
    /// The staged multipart body; the caller deletes it.
    public let bodyURL: URL
    /// Equals the Content-Length header and the file size.
    public let contentLength: Int64
    /// What `initial_prompt` carries; nil when the field is left out.
    public let initialPrompt: String?
    /// What `language` carries (lowercased); nil when left out.
    public let language: String?
    /// What `harmonize` carries; nil when left out.
    public let harmonize: Bool?
    public let promptWasTrimmed: Bool
}

public struct CallSubmission: Sendable, Equatable {
    public let job: AcceptedJob
    public let serverVersion: EarmarkAPIVersion
    public let promptWasTrimmed: Bool
}

extension EarmarkClient {
    /// GET /v1/whoami. Errors as every other route.
    public func whoami() async throws -> EarmarkIdentity {
        let response = try await send(request(.get, "/v1/whoami"))
        return try decode(EarmarkIdentity.self, from: response, accepted: [200], route: "GET /v1/whoami")
    }

    /// POST /v1/summaries/warm with no body (contract section 18). One request,
    /// no retry. 202: the state (never throws for the body). Any other status:
    /// EarmarkError from the response, token redacted. No response:
    /// EarmarkError .noResponse. Cancelled: CancellationError.
    public func warmSummaryModel() async throws -> SummaryWarmState {
        let request = HTTPRequest(method: .post, url: endpoint.url(path: "/v1/summaries/warm"),
                                  headers: baseHeaders(), body: .none, timeout: Self.requestTimeout)
        let response = try await send(request)
        guard response.status == 202 else { throw httpError(response) }
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let state = object["state"] as? String else { return .other }
        switch state {
        case "loading": return .loading
        case "always_loaded": return .alwaysLoaded
        default: return .other
        }
    }

    /// Returns the server's version when it can take a call. Throws
    /// CallsUnsupportedError for a 404 from whoami, a 200 whose body is not a
    /// JSON object, a missing or unparsable api_version, or a version below 1.2.
    /// Every other error (401, 503, no response, cancellation) is rethrown as is.
    public func requireCalls() async throws -> EarmarkAPIVersion {
        let identity: EarmarkIdentity
        do {
            identity = try await whoami()
        } catch let error as EarmarkError {
            if error.reason == .notFound || error.reason == .unexpectedResponse {
                throw CallsUnsupportedError(serverVersion: nil)
            }
            throw error
        }
        guard let version = identity.apiVersion else { throw CallsUnsupportedError(serverVersion: nil) }
        guard version.supportsCalls else { throw CallsUnsupportedError(serverVersion: version) }
        return version
    }

    /// Builds the form and writes it to stagingDirectory. No network. A caller
    /// that sends the request itself must call requireCalls() first.
    public func prepareCallUpload(
        near: URL, far: URL, options: CallOptions = CallOptions(),
        stagingDirectory: URL, boundary: String = MultipartForm.makeBoundary()
    ) async throws -> PreparedCallUpload {
        try Task.checkCancellation()
        let language = try checkCallInputs(near: near, far: far, language: options.language)
        let trimmed = InitialPrompt.trim(options.initialPrompt)

        var form = try MultipartForm(boundary: boundary)
        var promptText: String?
        if let text = trimmed.text, !text.isEmpty {
            promptText = text
            form.append(.text(name: "initial_prompt", value: text))
        }
        if let language { form.append(.text(name: "language", value: language)) }
        if let harmonize = options.harmonize {
            form.append(.text(name: "harmonize", value: harmonize ? "true" : "false"))
        }
        form.append(.file(name: "near", filename: near.lastPathComponent,
                          contentType: Self.contentType(for: near), url: near))
        form.append(.file(name: "far", filename: far.lastPathComponent,
                          contentType: Self.contentType(for: far), url: far))

        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        } catch {
            throw EarmarkRequestError.stagingFailed("could not create the staging directory")
        }
        let bodyURL = stagingDirectory.appendingPathComponent("earmark-call-\(UUID().uuidString).multipart")
        let length = try await form.write(to: bodyURL)

        var headers = baseHeaders()
        headers["Content-Type"] = form.contentType
        headers["Content-Length"] = String(length)
        let request = HTTPRequest(method: .post, url: endpoint.url(path: "/v1/calls"),
                                  headers: headers, body: .file(bodyURL),
                                  timeout: Self.uploadTimeout)
        return PreparedCallUpload(request: request, bodyURL: bodyURL, contentLength: length,
                                  initialPrompt: promptText, language: language,
                                  harmonize: options.harmonize, promptWasTrimmed: trimmed.wasTrimmed)
    }

    /// Reads a submit answer (202 {"job_id","status"}).
    public func acceptedCallJob(from response: HTTPResponse) throws -> AcceptedJob {
        try decode(AcceptedJob.self, from: response, accepted: [200, 201, 202], route: "POST /v1/calls")
    }

    /// Checks the local inputs, then requireCalls(), then prepares, sends and
    /// deletes the staged body (on every path).
    public func submitCall(near: URL, far: URL, options: CallOptions = CallOptions(),
                           stagingDirectory: URL) async throws -> CallSubmission {
        try Task.checkCancellation()
        _ = try checkCallInputs(near: near, far: far, language: options.language)
        let version = try await requireCalls()
        let prepared = try await prepareCallUpload(near: near, far: far, options: options,
                                                   stagingDirectory: stagingDirectory)
        defer { try? FileManager.default.removeItem(at: prepared.bodyURL) }
        let response = try await send(prepared.request)
        let job = try acceptedCallJob(from: response)
        return CallSubmission(job: job, serverVersion: version, promptWasTrimmed: prepared.promptWasTrimmed)
    }

    /// GET /v1/jobs/{id}/transcript?format=json, requiring a "channels" block.
    public func callTranscript(_ id: JobID) async throws -> EarmarkTranscript {
        let route = "GET /v1/jobs/{id}/transcript"
        let response = try await send(request(.get, "/v1/jobs/\(id.rawValue)/transcript",
                                              query: [URLQueryItem(name: "format", value: "json")]))
        let transcript = try decode(EarmarkTranscript.self, from: response, accepted: [200], route: route)
        guard transcript.channels != nil else {
            throw EarmarkError.unexpectedResponse(response, route: route)
        }
        return transcript
    }

    /// Language first, then near and far each present and non-empty. Returns
    /// the normalized language. Sends nothing.
    func checkCallInputs(near: URL, far: URL, language: String?) throws -> String? {
        let normalized = try WhisperLanguage.normalize(language)
        for (field, url) in [("near", near), ("far", far)] {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (attributes[.size] as? NSNumber)?.int64Value
            else { throw EarmarkRequestError.fileMissing(field: field) }
            if size == 0 { throw EarmarkRequestError.fileEmpty(field: field) }
        }
        return normalized
    }
}

// MARK: Links (contract section 19)

public struct LinkOptions: Sendable, Equatable {
    /// The raw glossary; trimmed by the client.
    public var initialPrompt: String?
    /// Any case; nil or blank means detect.
    public var language: String?

    public init(initialPrompt: String? = nil, language: String? = nil) {
        self.initialPrompt = initialPrompt
        self.language = language
    }
}

public struct PreparedLinkRequest: Sendable, Equatable {
    /// POST <base>/v1/links, body .bytes(JSON), headers set.
    public let request: HTTPRequest
    /// What initial_prompt carries; nil when left out.
    public let initialPrompt: String?
    /// What language carries (lowercased); nil when left out.
    public let language: String?
    public let promptWasTrimmed: Bool
}

extension EarmarkClient {
    private struct LinkRequestBody: Encodable {
        let url: String
        let initialPrompt: String?
        let language: String?

        private enum CodingKeys: String, CodingKey {
            case url, initialPrompt = "initial_prompt", language
        }
    }

    /// Builds the request. No network. Throws EarmarkRequestError.unknownLanguage.
    /// The link is sent exactly as `link.text`, never escaped or re-encoded.
    public func prepareLinkRequest(_ link: LinkAddress,
                                   options: LinkOptions = LinkOptions()) throws -> PreparedLinkRequest {
        let language = try WhisperLanguage.normalize(options.language)
        let trimmed = InitialPrompt.trim(options.initialPrompt)
        var promptText: String?
        if let text = trimmed.text, !text.isEmpty { promptText = text }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(LinkRequestBody(url: link.text, initialPrompt: promptText,
                                                      language: language))
        } catch {
            throw EarmarkRequestError.invalidForm("the link request could not be encoded")
        }
        var headers = baseHeaders()
        headers["Content-Type"] = "application/json"
        let request = HTTPRequest(method: .post, url: endpoint.url(path: "/v1/links"),
                                  headers: headers, body: .bytes(data), timeout: Self.requestTimeout)
        return PreparedLinkRequest(request: request, initialPrompt: promptText, language: language,
                                   promptWasTrimmed: trimmed.wasTrimmed)
    }

    /// As requireCalls(): whoami, then the version. Throws LinksUnsupportedError for
    /// a 404, an unexpected-response (body not an object), a missing or unparsable
    /// api_version, or one below 1.5. Every other error is rethrown as is.
    public func requireLinks() async throws -> EarmarkAPIVersion {
        let identity: EarmarkIdentity
        do {
            identity = try await whoami()
        } catch let error as EarmarkError {
            if error.reason == .notFound || error.reason == .unexpectedResponse {
                throw LinksUnsupportedError(serverVersion: nil)
            }
            throw error
        }
        guard let version = identity.apiVersion else { throw LinksUnsupportedError(serverVersion: nil) }
        guard version.supportsLinks else { throw LinksUnsupportedError(serverVersion: version) }
        return version
    }

    /// 200/201/202: the job. 404: LinksUnsupportedError(serverVersion: nil).
    /// Any other status: EarmarkError (token redacted). 2xx with an unreadable
    /// body: EarmarkError.unexpectedResponse(route: "POST /v1/links").
    public func acceptedLinkJob(from response: HTTPResponse) throws -> AcceptedJob {
        if response.status == 404 { throw LinksUnsupportedError(serverVersion: nil) }
        return try decode(AcceptedJob.self, from: response, accepted: [200, 201, 202],
                          route: "POST /v1/links")
    }

    /// Checks the language, then requireLinks(), then prepares, sends, reads the answer.
    public func submitLink(_ link: LinkAddress,
                           options: LinkOptions = LinkOptions()) async throws -> AcceptedJob {
        try Task.checkCancellation()
        _ = try WhisperLanguage.normalize(options.language)
        _ = try await requireLinks()
        let prepared = try prepareLinkRequest(link, options: options)
        let response = try await send(prepared.request)
        return try acceptedLinkJob(from: response)
    }

    /// POST /v1/links alone (no whoami), with `timeout` on the request: for the share
    /// extension (DESIGN 4.18). Same answers as submitLink after its version check:
    /// 404 -> LinksUnsupportedError(serverVersion: nil); other non-2xx -> EarmarkError
    /// (token redacted); no answer -> EarmarkError(noResponse:) through send(_:).
    /// Throws EarmarkRequestError.unknownLanguage before sending.
    public func submitLinkDirectly(_ link: LinkAddress, options: LinkOptions = LinkOptions(),
                                   timeout: TimeInterval) async throws -> AcceptedJob {
        try Task.checkCancellation()
        var prepared = try prepareLinkRequest(link, options: options).request
        prepared.timeout = timeout
        let response = try await send(prepared)
        return try acceptedLinkJob(from: response)
    }
}
