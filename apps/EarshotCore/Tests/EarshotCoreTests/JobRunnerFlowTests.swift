import Foundation
import Testing
import EarshotCore

struct JobRunnerFlowTests {
    private let id = TestEnv.jobID

    @Test func happyTranscription() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript(texts: ["hi"]))
        let outcome = try await h.transcriptionRunner().run()
        guard case .finished(let transcript, let state) = outcome else { Issue.record("\(outcome)"); return }
        #expect(transcript.segments.map(\.text) == ["hi"])
        #expect(state.phase == .done)
        #expect(state.jobID == id)
        #expect(h.store.current == state)
        #expect(h.calls == ["POST /v1/transcriptions", "GET /v1/jobs/\(id)", "GET /v1/jobs/\(id)/transcript"])
    }

    @Test func happySummary() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(text: "## Notes\n"))
        let outcome = try await h.summaryRunner().run()
        guard case .finished(let summary, _) = outcome else { Issue.record("\(outcome)"); return }
        #expect(summary.text == "## Notes\n")
        #expect(h.calls.first == "POST /v1/summaries")
        #expect(h.calls.last == "GET /v1/jobs/\(id)/summary")
    }

    @Test func failedJobEnds() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let text = "the audio could not be decoded"
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("failed", error: text))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .failed(JobFailure(reason: .failed, detail: text), cleanup: .deleted))
        #expect(h.calls(.delete) == ["/v1/jobs/\(id)"])
        #expect(h.store.current?.phase == .failed)
        #expect(h.store.current?.jobID == nil)
        #expect(h.store.current?.failure?.detail == text)
    }

    @Test func skippedJobEnds() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("skipped", error: "the audio is silent"))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .failed(JobFailure(reason: .skipped, detail: "the audio is silent"), cleanup: .deleted))
        #expect(h.store.current?.jobID == nil)
    }

    @Test func failedWithoutErrorUsesStatus() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("failed"))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .failed(JobFailure(reason: .failed, detail: "failed"), cleanup: .deleted))
    }

    @Test func cleanupFailureIsReported() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("failed", error: "x"))
        h.transport.enqueue(JobScript.error(500, "boom"))
        let outcome = try await h.transcriptionRunner().run()
        guard case .failed(let f, let cleanup) = outcome else { Issue.record("\(outcome)"); return }
        #expect(f.reason == .failed)
        guard case .failed(let e)? = cleanup else { Issue.record("\(String(describing: cleanup))"); return }
        #expect(e.status == 500)
        #expect(h.store.current?.phase == .failed)
    }

    @Test func failedSummaryMapsReason() async throws {
        let cases: [(String, SummaryFailureReason)] = [
            ("the transcript and instructions do not fit the model's context (9 > 8)", .doesNotFit),
            ("the summary was cut off (max tokens)", .cutOff),
            ("summaries are not configured", .notConfigured),
        ]
        for (text, expected) in cases {
            let h = try RunnerHarness()
            defer { h.cleanup() }
            h.transport.enqueue(JobScript.accepted())
            h.transport.enqueue(JobScript.job("failed", kind: "summary", error: text))
            h.transport.enqueue(JobScript.deleted())
            let outcome = try await h.summaryRunner().run()
            guard case .failed(let f, _) = outcome else { Issue.record("\(outcome)"); continue }
            #expect(f.summaryFailure.reason == expected)
            #expect(f.summaryFailure.detail == text)
        }
    }

    @Test func blankSummaryFails() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(text: " \n\u{3000}"))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.summaryRunner().run()
        guard case .failed(let f, let cleanup) = outcome else { Issue.record("\(outcome)"); return }
        #expect(f == JobFailure(reason: .emptySummary, detail: "earmark returned an empty summary"))
        #expect(cleanup == .deleted)
        #expect(f.summaryFailure.reason == .other)
        #expect(h.calls(.delete).count == 1)
        #expect(h.store.current?.phase == .failed)
    }

    @Test func nonBlankSummaryIsVerbatim() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(text: "  ## Notes\n"))
        let outcome = try await h.summaryRunner().run()
        guard case .finished(let s, _) = outcome else { Issue.record("\(outcome)"); return }
        #expect(Array(s.text.unicodeScalars) == Array("  ## Notes\n".unicodeScalars))
    }

    @Test(arguments: [413, 415, 422])
    func refusedTranscriptionFails(status: Int) async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.error(status, "no thanks"))
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .failed(JobFailure(reason: .refused, detail: "no thanks", status: status), cleanup: nil))
        #expect(h.store.current?.phase == .failed)
        #expect(h.store.current?.jobID == nil)
        #expect(h.calls(.delete).isEmpty)
    }

    @Test func refusedSummaryFails() async throws {
        let cases: [(Int, String, SummaryFailureReason)] = [
            (503, "summaries are not configured on this server", .notConfigured),
            (422, "transcript is too long (700000 > 400000)", .transcriptTooLong),
            (413, "request body too large", .transcriptTooLong),
        ]
        for (status, detail, expected) in cases {
            let h = try RunnerHarness()
            defer { h.cleanup() }
            h.transport.enqueue(JobScript.error(status, detail))
            let outcome = try await h.summaryRunner().run()
            guard case .failed(let f, let cleanup) = outcome else { Issue.record("\(outcome)"); continue }
            #expect(f.reason == .refused)
            #expect(f.status == status)
            #expect(cleanup == nil)
            #expect(f.summaryFailure.reason == expected)
        }
    }

    @Test func jobStore503OnSubmitIsTransient() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.error(503, "the job store is unavailable; try again shortly"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.uploads == 2)
    }

    @Test func errorTextIsVerbatim() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let text = "<b>bad</b> caf\u{e9} e\u{301}e http://192.0.2.7/x"
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("failed", error: text))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.transcriptionRunner().run()
        guard case .failed(let f, _) = outcome else { Issue.record("\(outcome)"); return }
        #expect(Array(f.detail.unicodeScalars) == Array(text.unicodeScalars))
    }

    @Test func requestRefusalSendsAndSavesNothing() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let empty = try TestEnv.writeAudio(Data(), named: "empty.flac", in: h.dir)
        let runners: [() async throws -> Void] = [
            { _ = try await h.transcriptionRunner(options: TranscriptionOptions(language: "xx")).run() },
            { _ = try await h.transcriptionRunner(audio: empty).run() },
            { _ = try await h.transcriptionRunner(audio: h.dir.appendingPathComponent("gone.flac")).run() },
            { _ = try await h.summaryRunner(transcript: " \n").run() },
            { _ = try await h.summaryRunner(instructions: " ").run() },
            { _ = try await h.summaryRunner(instructions: String(repeating: "x", count: 20_001)).run() },
        ]
        for run in runners {
            let error = await TestEnv.thrown(run)
            #expect(error is EarmarkRequestError)
        }
        #expect(h.transport.requests.isEmpty)
        #expect(h.store.saves.isEmpty)
        #expect(h.store.loadCount == 0)
    }

    @Test func authFailureThrowsAndKeepsState() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.error(401, "bad token"))
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
        #expect((error as? EarmarkError)?.reason == .unauthorized)
        #expect(h.store.current?.phase == .submitting)
    }
}
