import Foundation
import Testing
import EarshotCore

struct EarmarkModelsTests {
    private let id = "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"

    private func decode<T: Decodable>(_ type: T.Type, _ example: String) throws -> T {
        try JSONDecoder().decode(T.self, from: ContractExamples.data(example))
    }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func allExamplesArePresent() throws {
        for name in ["accepted", "job-queued", "error", "job-done", "transcript-json",
                     "deleted", "summary-job-done"] {
            #expect(try !ContractExamples.text(name).isEmpty, "\(name)")
        }
        #expect(throws: ContractExamples.Missing.self) { try ContractExamples.text("no-such-example") }
    }

    @Test func decodesAccepted() throws {
        let a = try decode(AcceptedJob.self, "accepted")
        #expect(a.jobID.rawValue == id)
        #expect(a.status == .queued)
    }

    @Test func decodesJobQueued() throws {
        let j = try decode(EarmarkJob.self, "job-queued")
        #expect(j.jobID.rawValue == id)
        #expect(j.kind == .transcription)
        #expect(j.status == .queued)
        #expect(!j.status.isTerminal)
        #expect(j.stage == nil)
        #expect(j.error == nil)
        #expect(j.createdAt == date("2026-11-28T09:00:00Z"))
        #expect(j.updatedAt == date("2026-11-28T09:00:00Z"))
        #expect(j.language == "en")
        #expect(j.durationSeconds == nil)
        #expect(j.purgedAt == nil)
        #expect(!j.isPurged)
    }

    @Test func decodesJobDone() throws {
        let j = try decode(EarmarkJob.self, "job-done")
        #expect(j.status == .done)
        #expect(j.status.isTerminal)
        #expect(j.stage == "transcribe")
        #expect(j.durationSeconds == 9.8)
        #expect(j.updatedAt == date("2026-11-28T09:10:05Z"))
        #expect(!j.isPurged)
    }

    @Test func decodesDeleted() throws {
        let j = try decode(EarmarkJob.self, "deleted")
        #expect(j.isPurged)
        #expect(j.purgedAt == date("2026-11-28T09:11:05Z"))
    }

    @Test func decodesSummaryJobDone() throws {
        let j = try decode(EarmarkJob.self, "summary-job-done")
        #expect(j.kind == .summary)
        #expect(j.language == nil)
        #expect(j.durationSeconds == nil)
        #expect(j.stage == "summarize")
    }

    @Test func decodesTranscriptJSON() throws {
        let t = try decode(EarmarkTranscript.self, "transcript-json")
        #expect(t.jobID?.rawValue == id)
        #expect(t.language == "en")
        #expect(t.durationSeconds == 9.8)
        #expect(t.segments == [
            .init(start: 0.0, end: 4.2, text: "Good morning, everyone."),
            .init(start: 4.2, end: 9.8, text: "Let's start with the roadmap."),
        ])
        #expect(t.warnings.isEmpty)
    }

    @Test func contractErrorExampleMapsToConflict() throws {
        let body = try ContractExamples.data("error")
        let e = EarmarkError(response: HTTPResponse(status: 409, body: body))
        #expect(e.reason == .conflict)
        #expect(e.detail == "this job has no transcript yet; it is queued")
    }

    @Test func ignoresUnknownFields() throws {
        func extended(_ example: String, inserting extra: String) throws -> Data {
            var text = try ContractExamples.text(example)
            let at = text.firstIndex(of: "{")!
            text.insert(contentsOf: extra, at: text.index(after: at))
            return Data(text.utf8)
        }
        let extra = #""future": 1, "nested": {"a": [1, {"b": null}]}, "tags": ["x"],"#
        for name in ["job-queued", "job-done", "deleted", "summary-job-done"] {
            let j = try JSONDecoder().decode(EarmarkJob.self, from: extended(name, inserting: extra))
            let expected = try decode(EarmarkJob.self, name)
            #expect(j == expected, "\(name)")
        }
        let a = try JSONDecoder().decode(AcceptedJob.self, from: extended("accepted", inserting: extra))
        let expectedAccepted = try decode(AcceptedJob.self, "accepted")
        #expect(a == expectedAccepted)
        var transcript = String(decoding: try extended("transcript-json", inserting: extra), as: UTF8.self)
        transcript = transcript.replacingOccurrences(
            of: #""text": "Good morning, everyone." }"#,
            with: #""text": "Good morning, everyone.", "speaker": {"id": 3}, "avg_logprob": -0.2 }"#)
        #expect(transcript.contains("avg_logprob"))
        let t = try JSONDecoder().decode(EarmarkTranscript.self, from: Data(transcript.utf8))
        let expectedTranscript = try decode(EarmarkTranscript.self, "transcript-json")
        #expect(t == expectedTranscript)
    }

    @Test func unknownKindDecodes() throws {
        let j = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "kind": "diarization", "status": "queued"}"#.utf8))
        #expect(j.kind == .unknown("diarization"))
        #expect(JobKind(rawValue: "diarization").rawValue == "diarization")
    }

    @Test func unknownStageDecodes() throws {
        let j = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "status": "running", "stage": "align-speakers"}"#.utf8))
        #expect(j.stage == "align-speakers")
        let none = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "status": "running", "stage": null}"#.utf8))
        #expect(none.stage == nil)
    }

    @Test func unknownStatusIsNotTerminal() throws {
        let j = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "status": "paused"}"#.utf8))
        #expect(j.status == .unknown("paused"))
        #expect(!j.status.isTerminal)
        #expect(JobStatus(rawValue: "Done") == .unknown("Done"))
        for s in [JobStatus.done, .failed, .skipped] { #expect(s.isTerminal) }
        for s in [JobStatus.queued, .running] { #expect(!s.isTerminal) }
    }

    @Test func missingKindIsNil() throws {
        let j = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "status": "done"}"#.utf8))
        #expect(j.kind == nil)
        let null = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "kind": null, "status": "done"}"#.utf8))
        #expect(null.kind == nil)
    }

    @Test func fractionalAndOffsetDatesParse() throws {
        let j = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "status": "done", "created_at": "2026-11-28T09:00:00.250Z", "updated_at": "2026-11-28T09:00:00+00:00"}"#.utf8))
        #expect(j.createdAt == date("2026-11-28T09:00:00Z").addingTimeInterval(0.25))
        #expect(j.updatedAt == date("2026-11-28T09:00:00Z"))
    }

    @Test func unparseableDateIsNil() throws {
        let j = try JSONDecoder().decode(EarmarkJob.self, from: Data(
            #"{"job_id": "a1", "status": "done", "created_at": "yesterday", "purged_at": "soon"}"#.utf8))
        #expect(j.createdAt == nil)
        #expect(j.purgedAt == nil)
        #expect(j.isPurged)
    }

    @Test func jobIDValidation() {
        #expect(JobID("abc_DEF-123") != nil)
        #expect(JobID(String(repeating: "a", count: 128)) != nil)
        for bad in ["", String(repeating: "a", count: 129), "../x", "a/b", "a?b", "a%2Fb", "a b", "caf\u{e9}"] {
            #expect(JobID(bad) == nil, "\(bad)")
        }
    }

    @Test func transcriptDefaults() throws {
        let t = try JSONDecoder().decode(EarmarkTranscript.self, from: Data(#"{"segments": [], "warnings": null}"#.utf8))
        #expect(t.warnings == [])
        #expect(t.jobID == nil)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(EarmarkTranscript.self, from: Data(#"{"warnings": []}"#.utf8))
        }
    }
}
