import Foundation
import Testing
import EarshotCore

struct JobStateCodingTests {
    private let id = TestEnv.jobID
    private let t0 = Date(timeIntervalSince1970: 1_795_856_400)

    private func decode(_ json: String) throws -> JobState {
        try JSONDecoder().decode(JobState.self, from: Data(json.utf8))
    }

    private func object(_ state: JobState) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try JSONSerialization.jsonObject(with: encoder.encode(state)) as? [String: Any] ?? [:]
    }

    private func isInvalid(_ json: String) -> Bool { (try? decode(json)) == nil }

    @Test func roundTripsEveryPhase() throws {
        let failure = JobFailure(reason: .failed, detail: "boom")
        for phase in JobPhase.allCases {
            let state = JobState(key: "ddb7cfc0ce7f9260", phase: phase,
                                 jobID: [.submitting, .failed].contains(phase) ? nil : id,
                                 startedAt: t0, submittedAt: phase == .submitting ? nil : t0,
                                 resubmits: 2, failure: phase == .failed ? failure : nil)
            let data = try JSONEncoder().encode(state)
            #expect(try JSONDecoder().decode(JobState.self, from: data) == state, "\(phase)")
        }
    }

    @Test func readsCLITranscriptionEntry() throws {
        let s = try decode(#"{"job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01", "key": "ddb7cfc0ce7f9260", "submitted_at": "2026-11-28T10:00:00+01:00"}"#)
        #expect(s.phase == .waiting)
        #expect(s.jobID == id)
        #expect(s.submittedAt == t0)
        #expect(s.resubmits == 0)
        #expect(s.startedAt == nil)
    }

    @Test func readsCLISummaryFile() throws {
        let s = try decode(#"{"key": "3467c0f2e22c795a", "job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"}"#)
        #expect(s.phase == .waiting)
        #expect(s.key == "3467c0f2e22c795a")
    }

    @Test func entryWithoutJobIDOrPhaseIsInvalid() {
        #expect(isInvalid(#"{"key": "k"}"#))
        #expect(isInvalid(#"{"key": "k", "job_id": null}"#))
        #expect(isInvalid(#"{"job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"}"#))
        #expect(isInvalid(#"{"key": "", "job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"}"#))
    }

    @Test func invalidJobIDIsInvalid() {
        #expect(isInvalid(#"{"key": "k", "job_id": "../x"}"#))
    }

    @Test func unknownPhaseIsInvalid() {
        #expect(isInvalid(#"{"key": "k", "phase": "paused", "job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"}"#))
    }

    @Test func invariantsAreEnforced() {
        let jid = #""job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01""#
        let fail = #""failure": {"reason": "failed", "detail": "x"}"#
        #expect(isInvalid(#"{"key": "k", "phase": "waiting"}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "done"}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "deleting"}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "submitting", \#(jid)}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "failed", \#(jid), \#(fail)}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "failed"}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "done", \#(jid), \#(fail)}"#))
        #expect(isInvalid(#"{"key": "k", "phase": "submitting", "resubmits": -1}"#))
        #expect(!isInvalid(#"{"key": "k", "phase": "failed", \#(fail)}"#))
    }

    @Test func unreadableDateIsNil() throws {
        let s = try decode(#"{"key": "k", "phase": "submitting", "started_at": "yesterday"}"#)
        #expect(s.startedAt == nil)
        #expect(isInvalid(#"{"key": "k", "phase": "submitting", "started_at": 5}"#))
    }

    @Test func omitsNilFields() throws {
        let o = try object(JobState(key: "k", phase: .submitting))
        #expect(o["job_id"] == nil)
        #expect(o["submitted_at"] == nil)
        #expect(o["started_at"] == nil)
        #expect(o["failure"] == nil)
        #expect(o["resubmits"] as? Int == 0)
        #expect(o["phase"] as? String == "submitting")
    }

    @Test func datesAreWholeSecondsUTC() throws {
        let o = try object(JobState(key: "k", phase: .submitting, startedAt: Date(timeIntervalSince1970: 1_795_856_400.9)))
        #expect(o["started_at"] as? String == "2026-11-28T09:00:00Z")
    }

    @Test func failureRoundTrips() throws {
        for reason in JobFailure.Reason.allCases {
            for status in [nil, 422] as [Int?] {
                let f = JobFailure(reason: reason, detail: "d \u{e9}", status: status)
                let back = try JSONDecoder().decode(JobFailure.self, from: JSONEncoder().encode(f))
                #expect(back == f)
            }
        }
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(JobFailure.self, from: Data(#"{"reason": "odd", "detail": "x"}"#.utf8))
        }
        let json = try JSONEncoder().encode(JobFailure(reason: .lost, detail: "x"))
        #expect(!String(decoding: json, as: UTF8.self).contains("status"))
    }

    @Test func unknownKeysIgnored() throws {
        let s = try decode(#"{"key": "k", "phase": "submitting", "extra": {"a": [1]}, "n": 3}"#)
        #expect(s.key == "k")
    }

    @Test func summaryFailureMapping() {
        func reason(_ f: JobFailure) -> SummaryFailureReason { f.summaryFailure.reason }
        #expect(reason(JobFailure(reason: .failed, detail: "the summary was cut off at 10")) == .cutOff)
        #expect(reason(JobFailure(reason: .skipped, detail: "skipped")) == .other)
        #expect(reason(JobFailure(reason: .refused, detail: "summaries are not configured", status: 503)) == .notConfigured)
        #expect(reason(JobFailure(reason: .refused, detail: "x", status: 413)) == .transcriptTooLong)
        #expect(reason(JobFailure(reason: .refused, detail: "transcript is too long (9)", status: 422)) == .transcriptTooLong)
        #expect(reason(JobFailure(reason: .refused, detail: "other", status: 422)) == .other)
        #expect(reason(JobFailure(reason: .refused, detail: "x", status: 415)) == .other)
        #expect(reason(JobFailure(reason: .lost, detail: JobFailure.lostDetail)) == .other)
        #expect(JobFailure(reason: .emptySummary, detail: "d").summaryFailure.detail == "d")
    }
}
