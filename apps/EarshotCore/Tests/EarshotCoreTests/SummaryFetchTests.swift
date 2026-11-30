import Foundation
import Testing
import EarshotCore

struct SummaryFetchTests {
    private func fetch(_ body: String, status: Int = 200) async -> (Result<EarmarkSummary, EarmarkError>, FakeTransport) {
        let t = FakeTransport()
        t.enqueue(.json(status, body))
        do { return (.success(try await TestEnv.client(t).summary(TestEnv.jobID)), t) }
        catch { return (.failure(error as! EarmarkError), t) }
    }

    private func scalars(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }

    @Test func decodesContractExample() async throws {
        let (r, _) = await fetch(try ContractExamples.text("summary"))
        let s = try r.get()
        #expect(s.jobID?.rawValue == "7b1e4d9a2c3f4e5a8b6c0d1e2f3a4b5c")
        #expect(s.model == "example-model")
        #expect(scalars(s.text) == scalars("## Decisions\n\n- Ship the roadmap in March.\n"))
        #expect(s.warnings == [])
    }

    @Test func textIsVerbatim() async throws {
        let text = "  \r\n<b>x</b> [a](http://192.0.2.1) \u{e9}e\u{301}\n\n"
        let body = String(decoding: try JSONSerialization.data(withJSONObject: ["text": text]), as: UTF8.self)
        let (r, _) = await fetch(body)
        #expect(scalars(try r.get().text) == scalars(text))
    }

    @Test func emptyTextDecodes() async throws {
        let (r, _) = await fetch(#"{"text": ""}"#)
        #expect(try r.get().text == "")
    }

    @Test func warningsAreKept() async throws {
        let (r, _) = await fetch(#"{"text": "x", "warnings": ["w1", "w2"]}"#)
        #expect(try r.get().warnings == ["w1", "w2"])
    }

    @Test func missingOptionalFields() async throws {
        let (r, _) = await fetch(#"{"text": "x", "warnings": null, "model": null}"#)
        let s = try r.get()
        #expect(s.jobID == nil)
        #expect(s.model == nil)
        #expect(s.warnings == [])
    }

    @Test func ignoresUnknownFields() async throws {
        let (r, _) = await fetch(#"{"text": "x", "extra": {"a": [1, 2, {"b": null}]}, "n": 3}"#)
        #expect(try r.get().text == "x")
    }

    @Test func missingOrNullTextIsUnexpected() async {
        for body in ["{}", #"{"text": null}"#] {
            let (r, _) = await fetch(body)
            guard case .failure(let e) = r else { Issue.record("decoded"); continue }
            #expect(e.reason == .unexpectedResponse)
            #expect(e.detail.contains("GET /v1/jobs/{id}/summary"))
        }
    }

    @Test func wrongTypeIsUnexpected() async {
        let (r, _) = await fetch(#"{"text": "x", "model": 3}"#)
        guard case .failure(let e) = r else { Issue.record("decoded"); return }
        #expect(e.reason == .unexpectedResponse)
        #expect(e.detail.contains("GET /v1/jobs/{id}/summary"))
    }

    @Test func summaryRequestsTheSummaryRoute() async throws {
        let (_, t) = await fetch(#"{"text": "x"}"#)
        let r = try #require(t.requests.first)
        #expect(r.method == .get)
        #expect(r.url.path == "/v1/jobs/\(TestEnv.jobID.rawValue)/summary")
        #expect(r.url.query == nil)
        #expect(r.timeout == EarmarkClient.requestTimeout)
    }

    @Test func summaryExamplesArePresent() throws {
        for name in ["summary-accepted", "summary-error", "summary"] {
            #expect(!(try ContractExamples.text(name)).isEmpty)
        }
    }

    @Test func contractErrorExampleIsConflict() async throws {
        let body = try ContractExamples.text("summary-error")
        let (r, _) = await fetch(body, status: 409)
        guard case .failure(let e) = r else { Issue.record("decoded"); return }
        #expect(e.reason == .conflict)
        #expect(e.detail == "this job has no summary yet; it is queued")
    }

    @Test func httpErrorsThrowEarmarkError() async {
        let cases: [(Int, String, EarmarkError.Reason)] = [
            (409, "this job is a transcription; fetch its transcript from /v1/jobs/{job_id}/transcript", .conflict),
            (410, "this job was deleted; its summary is gone", .gone),
            (404, "no such job", .notFound),
            (500, "the summary of this job is unreadable; send the transcript again", .other(status: 500)),
        ]
        for (status, detail, reason) in cases {
            let (r, _) = await fetch(#"{"detail": "\#(detail)"}"#, status: status)
            guard case .failure(let e) = r else { Issue.record("decoded"); continue }
            #expect(e.reason == reason)
            #expect(e.detail == detail)
        }
    }

    @Test func transportFailureIsNoResponse() async {
        struct Boom: Error {}
        let t = FakeTransport()
        t.enqueue(failure: Boom())
        let error = await TestEnv.thrown { try await TestEnv.client(t).summary(TestEnv.jobID) }
        #expect((error as? EarmarkError)?.reason == .noResponse)
    }
}
