import Foundation
import Testing
import EarshotCore

struct EarmarkSubmitTests {
    private let acceptedBody = #"{"job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01", "status": "queued"}"#

    /// A temp directory with `audio/` and `staging/` paths.
    private struct Sandbox {
        let root: URL
        var staging: URL { root.appendingPathComponent("staging") }
        func audio(_ name: String = "far_remote.flac", _ bytes: Data = Data("flac".utf8)) throws -> URL {
            try TestEnv.writeAudio(bytes, named: name, in: root)
        }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func sandbox() throws -> Sandbox { Sandbox(root: try RepoFiles.temporaryDirectory()) }

    private func prepare(_ options: TranscriptionOptions = TranscriptionOptions(),
                         audio: String = "far_remote.flac",
                         bytes: Data = Data("flac".utf8)) async throws -> (PreparedTranscriptionUpload, [MultipartParser.Part], FakeTransport) {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        let client = TestEnv.client(transport)
        let url = try box.audio(audio, bytes)
        let prepared = try await client.prepareTranscriptionUpload(audio: url, options: options, stagingDirectory: box.staging)
        let data = try Data(contentsOf: prepared.bodyURL)
        let parts = try MultipartParser.parse(data, contentType: prepared.request.headers["Content-Type"] ?? "")
        return (prepared, parts, transport)
    }

    private func text(_ part: MultipartParser.Part) -> String { String(decoding: part.body, as: UTF8.self) }

    @Test func formHasOnlyFileWhenNoOptions() async throws {
        let (_, parts, _) = try await prepare()
        #expect(parts.map(\.name) == ["file"])
    }

    @Test func formHasPromptAndLanguageWhenGiven() async throws {
        let (p, parts, _) = try await prepare(.init(initialPrompt: "  Kubernetes, Alex ", language: "de"))
        #expect(parts.map(\.name) == ["initial_prompt", "language", "file"])
        #expect(text(parts[0]) == "Kubernetes, Alex")
        #expect(text(parts[1]) == "de")
        #expect(p.initialPrompt == "Kubernetes, Alex")
        #expect(p.language == "de")
        #expect(!p.promptWasTrimmed)
    }

    @Test func formHasPromptOnly() async throws {
        let (p, parts, _) = try await prepare(.init(initialPrompt: "glossary"))
        #expect(parts.map(\.name) == ["initial_prompt", "file"])
        #expect(p.language == nil)
    }

    @Test func formHasLanguageOnly() async throws {
        let (p, parts, _) = try await prepare(.init(language: "fr"))
        #expect(parts.map(\.name) == ["language", "file"])
        #expect(p.initialPrompt == nil)
    }

    @Test func blankLanguageIsLeftOut() async throws {
        let (p, parts, _) = try await prepare(.init(initialPrompt: "   ", language: "  "))
        #expect(parts.map(\.name) == ["file"])
        #expect(p.language == nil)
        #expect(p.initialPrompt == nil)
    }

    @Test func languageIsLowercased() async throws {
        let (_, parts, _) = try await prepare(.init(language: "EN"))
        #expect(text(parts[0]) == "en")
    }

    @Test func promptTrimmedToEmptyIsLeftOut() async throws {
        let (p, parts, _) = try await prepare(.init(initialPrompt: "a" + String(repeating: ";", count: 1500)))
        #expect(parts.map(\.name) == ["file"])
        #expect(p.promptWasTrimmed)
        #expect(p.initialPrompt == nil)
    }

    @Test func longPromptIsTrimmedToCap() async throws {
        let prompt = (0..<400).map { "w\($0)" }.joined(separator: " ")
        let (p, parts, _) = try await prepare(.init(initialPrompt: prompt))
        #expect(p.promptWasTrimmed)
        #expect(text(parts[0]).unicodeScalars.count <= 1000)
        #expect(prompt.hasSuffix(text(parts[0])))
    }

    @Test func filePartCarriesAudioBytesNameAndType() async throws {
        let bytes = Data("head\r\n--earshot-x\r\n--\r\ntail".utf8) + Data([0, 255, 13, 10])
        let (_, parts, _) = try await prepare(audio: "far_remote.flac", bytes: bytes)
        #expect(parts[0].body == bytes)
        #expect(parts[0].filename == "far_remote.flac")
        #expect(parts[0].headers["Content-Type"] == "audio/flac")
        let (_, wav, _) = try await prepare(audio: "a.WAV")
        #expect(wav[0].headers["Content-Type"] == "audio/wav")
        let (_, m4a, _) = try await prepare(audio: "a.m4a")
        #expect(m4a[0].headers["Content-Type"] == "audio/mp4")
        let (_, mp3, _) = try await prepare(audio: "a.mp3")
        #expect(mp3[0].headers["Content-Type"] == "audio/mpeg")
        let (_, xyz, _) = try await prepare(audio: "a.xyz")
        #expect(xyz[0].headers["Content-Type"] == "application/octet-stream")
    }

    @Test func filenameIsSanitized() async throws {
        let (_, parts, _) = try await prepare(.init(filename: "a\"b\r\n.flac"))
        #expect(parts[0].filename == "a_b__.flac")
        let (_, empty, _) = try await prepare(.init(filename: ""))
        #expect(empty[0].filename == "audio")
    }

    @Test func requestIsPostToTranscriptions() async throws {
        let (p, _, transport) = try await prepare()
        let r = p.request
        #expect(r.method == .post)
        #expect(r.url.absoluteString == "https://earmark.example.invalid/v1/transcriptions")
        #expect(r.timeout == EarmarkClient.uploadTimeout)
        #expect(EarmarkClient.uploadTimeout == 600)
        #expect(EarmarkClient.requestTimeout == 60)
        #expect(r.headers.fields.map(\.name) == ["Authorization", "Accept", "Content-Type", "Content-Length"])
        #expect(r.headers["Authorization"] == "Bearer test-token-not-real-0001")
        #expect(r.headers["Accept"] == "application/json")
        #expect(r.headers["Content-Type"]?.hasPrefix("multipart/form-data; boundary=earshot-") == true)
        #expect(transport.sent.isEmpty)
    }

    @Test func contentLengthHeaderMatchesSentBody() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        transport.enqueue(.json(202, acceptedBody))
        let client = TestEnv.client(transport)
        _ = try await client.submitTranscription(audio: try box.audio(), options: .init(initialPrompt: "x", language: "en"),
                                                 stagingDirectory: box.staging)
        let sent = try #require(transport.sent.first)
        let body = try #require(sent.body)
        #expect(sent.request.headers["Content-Length"] == String(body.count))
        let parts = try MultipartParser.parse(body, contentType: sent.request.headers["Content-Type"] ?? "")
        #expect(parts.map(\.name) == ["initial_prompt", "language", "file"])
    }

    @Test func preparedRequestStreamsFromStagedFile() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        let client = TestEnv.client(transport)
        let p = try await client.prepareTranscriptionUpload(audio: try box.audio(), stagingDirectory: box.staging)
        #expect(p.request.body == .file(p.bodyURL))
        #expect(FileManager.default.fileExists(atPath: p.bodyURL.path))
        #expect(p.bodyURL.deletingLastPathComponent().standardizedFileURL == box.staging.standardizedFileURL)
        #expect(p.bodyURL.lastPathComponent.hasPrefix("earmark-upload-"))
        let data = try Data(contentsOf: p.bodyURL)
        #expect(Int64(data.count) == p.contentLength)
        #expect(p.request.headers["Content-Length"] == String(p.contentLength))
        _ = try MultipartParser.parse(data, contentType: p.request.headers["Content-Type"] ?? "")
        #expect(transport.sent.isEmpty)
    }

    @Test func submitDeletesStagedBody() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let audio = try box.audio()
        let transport = FakeTransport()
        let client = TestEnv.client(transport)

        transport.enqueue(.json(202, acceptedBody))
        let ok = try await client.submitTranscription(audio: audio, stagingDirectory: box.staging)
        #expect(ok.job.jobID == TestEnv.jobID)
        #expect(TestEnv.contents(box.staging).isEmpty)

        transport.enqueue(.json(413, #"{"detail": "too big"}"#))
        let tooLarge = await TestEnv.thrown { try await client.submitTranscription(audio: audio, stagingDirectory: box.staging) }
        #expect((tooLarge as? EarmarkError)?.reason == .tooLarge)
        #expect(TestEnv.contents(box.staging).isEmpty)

        transport.enqueue(failure: URLError(.notConnectedToInternet))
        let down = await TestEnv.thrown { try await client.submitTranscription(audio: audio, stagingDirectory: box.staging) }
        #expect((down as? EarmarkError)?.reason == .noResponse)
        #expect(TestEnv.contents(box.staging).isEmpty)

        transport.enqueue(.json(202, #"{"job_id": "../x"}"#))
        let bad = await TestEnv.thrown { try await client.submitTranscription(audio: audio, stagingDirectory: box.staging) }
        #expect((bad as? EarmarkError)?.reason == .unexpectedResponse)
        #expect(TestEnv.contents(box.staging).isEmpty)
    }

    @Test func submitReportsPromptTrimmed() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        transport.enqueue(.json(201, acceptedBody))
        let r = try await TestEnv.client(transport).submitTranscription(
            audio: try box.audio(), options: .init(initialPrompt: String(repeating: "x", count: 2000)),
            stagingDirectory: box.staging)
        #expect(r.promptWasTrimmed)
    }

    @Test func acceptedJobFromResponseDecodes() throws {
        let client = TestEnv.client(FakeTransport())
        let ok = try client.acceptedJob(from: HTTPResponse(status: 202, body: try ContractExamples.data("accepted")))
        #expect(ok.jobID == TestEnv.jobID)
        #expect(ok.status == .queued)
        let wrongStatus = Result { try client.acceptedJob(from: .json(422, #"{"detail": "the uploaded file is empty"}"#)) }
        #expect((wrongStatus.failure as? EarmarkError)?.reason == .rejected)
        let badBody = Result { try client.acceptedJob(from: .json(202, "not json")) }
        #expect((badBody.failure as? EarmarkError)?.reason == .unexpectedResponse)
    }

    @Test func emptyAudioIsRefusedBeforeSending() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        let audio = try box.audio("empty.flac", Data())
        let error = await TestEnv.thrown {
            try await TestEnv.client(transport).submitTranscription(audio: audio, stagingDirectory: box.staging)
        }
        #expect(error as? EarmarkRequestError == .fileEmpty(field: "file"))
        #expect(transport.sent.isEmpty)
    }

    @Test func missingAudioIsRefused() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        let error = await TestEnv.thrown {
            try await TestEnv.client(transport).submitTranscription(
                audio: box.root.appendingPathComponent("gone.flac"), stagingDirectory: box.staging)
        }
        #expect(error as? EarmarkRequestError == .fileMissing(field: "file"))
        #expect(transport.sent.isEmpty)
    }

    @Test func unknownLanguageIsRefusedBeforeStaging() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        let audio = try box.audio()
        let error = await TestEnv.thrown {
            try await TestEnv.client(transport).submitTranscription(
                audio: audio, options: .init(language: "english"), stagingDirectory: box.staging)
        }
        #expect(error as? EarmarkRequestError == .unknownLanguage("english"))
        #expect(!FileManager.default.fileExists(atPath: box.staging.path))
        #expect(transport.sent.isEmpty)
    }

    @Test func cancelledBeforeStagingWritesNothing() async throws {
        let box = try sandbox()
        defer { box.remove() }
        let transport = FakeTransport()
        let client = TestEnv.client(transport)
        let audio = try box.audio()
        let staging = box.staging
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await client.prepareTranscriptionUpload(audio: audio, stagingDirectory: staging)
        }
        let error = await TestEnv.thrown { try await task.value }
        #expect(error is CancellationError)
        #expect(!FileManager.default.fileExists(atPath: box.staging.path))
        #expect(transport.sent.isEmpty)
    }
}

private extension Result {
    var failure: Failure? { if case .failure(let e) = self { return e } else { return nil } }
}
