import Foundation
import Testing
import EarshotCore

struct SummarySubmitTests {
    private let accepted = #"{"job_id": "7b1e4d9a2c3f4e5a8b6c0d1e2f3a4b5c", "status": "queued"}"#

    private func fake(_ status: Int = 202, _ body: String? = nil) -> FakeTransport {
        let t = FakeTransport()
        t.enqueue(.json(status, body ?? accepted))
        return t
    }

    private func sentObject(_ t: FakeTransport) throws -> [String: Any] {
        let body = try #require(t.sent.first?.body)
        return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    private func scalars(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }

    private static let mix = "  lead \n\r\n\u{0}\u{1f}e\u{301} \u{e9} \u{2028}\u{85}\u{feff}\u{200b}😀👍🏽/\"\\<script>[x](javascript:y) trail \n"

    @Test func bodyHasExactlyTwoFields() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: "hello", instructions: "do it")
        let obj = try sentObject(t)
        #expect(Set(obj.keys) == ["transcript", "instructions"])
        #expect(obj["transcript"] is String)
        #expect(obj["instructions"] is String)
    }

    @Test func transcriptAndInstructionsAreUnaltered() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: Self.mix, instructions: Self.mix + "x")
        let obj = try sentObject(t)
        #expect(scalars(obj["transcript"] as! String) == scalars(Self.mix))
        #expect(scalars(obj["instructions"] as! String) == scalars(Self.mix + "x"))
    }

    @Test func largeTranscriptIsUnaltered() async throws {
        var text = ""
        for _ in 0..<200_000 { text += "ab日c" }
        text = String(text.unicodeScalars.prefix(400_000))
        #expect(text.unicodeScalars.count == 400_000)
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: text)
        #expect(scalars(try sentObject(t)["transcript"] as! String) == scalars(text))
    }

    @Test func defaultInstructionsAreSent() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: "hello")
        #expect(scalars(try sentObject(t)["instructions"] as! String) == scalars(SummaryInstructions.default))
    }

    @Test func requestIsPostToSummaries() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: "hello")
        let r = try #require(t.requests.first)
        #expect(r.method == .post)
        #expect(r.url.absoluteString == "https://earmark.example.invalid/v1/summaries")
        #expect(r.headers.fields.map(\.name) == ["Authorization", "Accept", "Content-Type"])
        #expect(r.headers["Content-Type"] == "application/json")
        #expect(r.timeout == EarmarkClient.requestTimeout)
        if case .bytes = r.body {} else { Issue.record("body is not .bytes") }
    }

    @Test func prefixIsKept() async throws {
        let ep = EarmarkEndpoint(string: "https://earmark.example.invalid/earmark/")!
        let t = FakeTransport()
        t.enqueue(.json(202, accepted))
        t.enqueue(.json(200, #"{"text": "x"}"#))
        let client = TestEnv.client(t, endpoint: ep)
        let job = try await client.submitSummary(transcript: "hello")
        _ = try await client.summary(job.jobID)
        #expect(t.requests[0].url.path == "/earmark/v1/summaries")
        #expect(t.requests[1].url.path == "/earmark/v1/jobs/\(job.jobID.rawValue)/summary")
    }

    @Test func acceptedAnswerDecodes() async throws {
        for status in [200, 201, 202] {
            let t = fake(status, try ContractExamples.text("summary-accepted"))
            let job = try await TestEnv.client(t).submitSummary(transcript: "hello")
            #expect(job.jobID.rawValue == "7b1e4d9a2c3f4e5a8b6c0d1e2f3a4b5c")
            #expect(job.status == .queued)
        }
    }

    @Test func acceptedWithBadBodyIsUnexpected() async throws {
        for body in ["{}", #"{"job_id": "../x"}"#] {
            let t = fake(202, body)
            let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello") }
            let e = try #require(error as? EarmarkError)
            #expect(e.reason == .unexpectedResponse)
            #expect(e.detail.contains("POST /v1/summaries"))
        }
    }

    @Test func instructionsOverCapAreRefused() async throws {
        let t = fake()
        let error = await TestEnv.thrown {
            try await TestEnv.client(t).submitSummary(transcript: "hello", instructions: String(repeating: "a", count: 20_001))
        }
        #expect(error as? EarmarkRequestError == .instructionsTooLong(characters: 20_001, limit: 20_000))
        #expect(t.sent.isEmpty)
    }

    @Test func instructionsAtCapAreSent() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: "hello", instructions: String(repeating: "a", count: 20_000))
        #expect(t.sent.count == 1)
    }

    @Test func capCountsScalarsNotCharacters() async throws {
        let t = fake()
        let text = String(repeating: "e\u{301}", count: 20_000)
        #expect(text.count == 20_000)
        let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello", instructions: text) }
        #expect(error as? EarmarkRequestError == .instructionsTooLong(characters: 40_000, limit: 20_000))
        #expect(t.sent.isEmpty)
    }

    @Test func capDoesNotCountUTF16() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: "hello", instructions: String(repeating: "😀", count: 20_000))
        #expect(t.sent.count == 1)
    }

    @Test func blankInstructionsAreRefused() async throws {
        for text in ["", " \n\t", "\u{a0}\u{3000}"] {
            let t = fake()
            let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello", instructions: text) }
            #expect(error as? EarmarkRequestError == .emptyInstructions)
            #expect(t.sent.isEmpty)
        }
    }

    @Test func blankTranscriptIsRefused() async throws {
        for text in ["", "\u{1c}\u{85} "] {
            let t = fake()
            let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: text) }
            #expect(error as? EarmarkRequestError == .emptyTranscript)
            #expect(t.sent.isEmpty)
        }
    }

    @Test func zeroWidthSpaceIsNotBlank() async throws {
        let t = fake()
        _ = try await TestEnv.client(t).submitSummary(transcript: "\u{200b}")
        #expect(t.sent.count == 1)
    }

    @Test func checksRunInOrder() async throws {
        let t = fake()
        let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "", instructions: "") }
        #expect(error as? EarmarkRequestError == .emptyInstructions)
    }

    @Test func cancelledBeforeSendSendsNothing() async throws {
        let t = fake()
        let client = TestEnv.client(t)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await client.submitSummary(transcript: "hello")
        }
        let error = await TestEnv.thrown { try await task.value }
        #expect(error is CancellationError)
        #expect(t.sent.isEmpty)
    }

    @Test func notConfiguredIs503Reason() async throws {
        let t = fake(503, #"{"detail": "summaries are not configured on this server (EARMARK_LLM_BACKEND)"}"#)
        let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello") }
        let e = try #require(error as? EarmarkError)
        #expect(e.status == 503)
        #expect(e.reason == .summariesNotConfigured)
        #expect(e.detail == "summaries are not configured on this server (EARMARK_LLM_BACKEND)")
        #expect(e.retryAfter == nil)
    }

    @Test func jobStore503StaysUnavailable() async throws {
        let t = FakeTransport()
        t.enqueue(.json(503, #"{"detail": "the job store is unavailable; try again shortly"}"#, headers: ["Retry-After": "5"]))
        let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello") }
        #expect((error as? EarmarkError)?.reason == .unavailable(retryAfter: 5))
    }

    @Test func proxy503StaysUnavailable() async throws {
        let t = FakeTransport()
        t.enqueue(status: 503, body: Data("<html><body>Service Unavailable</body></html>".utf8))
        let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello") }
        #expect((error as? EarmarkError)?.reason == .unavailable(retryAfter: nil))
    }

    @Test func bothRoutesSendBearerOnce() async throws {
        let t = FakeTransport()
        t.enqueue(.json(202, accepted))
        t.enqueue(.json(200, #"{"text": "x"}"#))
        let client = TestEnv.client(t)
        let job = try await client.submitSummary(transcript: "hello")
        _ = try await client.summary(job.jobID)
        for r in t.requests {
            #expect(r.headers.fields.filter { $0.name.lowercased() == "authorization" }.count == 1)
            #expect(r.headers["Authorization"] == "Bearer \(TestEnv.tokenText)")
            #expect(r.headers["Accept"] == "application/json")
        }
    }

    @Test func notConfiguredDetailIsRedacted() async throws {
        let t = fake(503, #"{"detail": "summaries are not configured; token \#(TestEnv.tokenText)"}"#)
        let error = await TestEnv.thrown { try await TestEnv.client(t).submitSummary(transcript: "hello") }
        let e = try #require(error as? EarmarkError)
        #expect(e.reason == .summariesNotConfigured)
        var dumped = ""
        dump(e, to: &dumped)
        for text in [e.detail, e.description, String(reflecting: e), dumped] {
            #expect(!text.contains(TestEnv.tokenText))
        }
    }
}
