import Foundation
import Testing
import EarshotCore

struct SummaryFailureTests {
    private typealias R = SummaryFailureReason
    private let doesNotFit = "the transcript and instructions do not fit the model's context"
    private let cutOff = "the summary was cut off"

    @Test func classifiesEachContractText() {
        #expect(R.classify(jobError: doesNotFit) == .doesNotFit)
        #expect(R.classify(jobError: cutOff) == .cutOff)
        #expect(R.classify(jobError: "summaries are not configured on the worker (EARMARK_LLM_BACKEND is none)") == .notConfigured)
    }

    @Test func classifiesPythonPrefixes() throws {
        let prefixes = try SummaryReference.load().failPrefixes
        #expect(prefixes.count == 3)
        #expect(prefixes.map { R.classify(jobError: $0) } == [.doesNotFit, .cutOff, .notConfigured])
        #expect(R.jobErrorPatterns.map(\.text) == prefixes)
    }

    @Test func matchesAsSubstringLikePython() {
        #expect(R.classify(jobError: "worker: the summary was cut off at 4096 tokens") == .cutOff)
    }

    @Test func isCaseSensitive() {
        #expect(R.classify(jobError: "The summary was cut off") == .other)
    }

    @Test func firstPatternWins() {
        #expect(R.classify(jobError: "\(cutOff); \(doesNotFit)") == .doesNotFit)
    }

    @Test func combiningMarkAfterMatchStillMatches() {
        #expect(R.classify(jobError: cutOff + "\u{301}") == .cutOff)
    }

    @Test func otherForUnknownNilAndEmpty() {
        #expect(R.classify(jobError: "model server timed out") == .other)
        #expect(R.classify(jobError: nil) == .other)
        #expect(R.classify(jobError: "") == .other)
    }

    @Test func everyReasonHasOneLineMessageAndHint() {
        for reason in R.allCases {
            for text in [reason.message, reason.hint] {
                #expect(!text.isEmpty)
                #expect(!text.contains("\n") && !text.contains("\r"))
                #expect(!text.unicodeScalars.contains { $0.value == 0x2014 || $0.value == 0x2013 })
            }
        }
        #expect(Set(R.allCases.map(\.message)).count == R.allCases.count)
    }

    @Test func hintsAreExact() {
        let table: [(R, String, String)] = [
            (.doesNotFit, "This meeting is too long for the summary model.",
             "Ask the person who runs earmark to give the model a larger context."),
            (.cutOff, "The summary was cut off before the model finished.",
             "Ask the person who runs earmark to raise the summary length limit, then tap Summarize again."),
            (.notConfigured, "Summaries are not set up on earmark.",
             "Ask the person who runs earmark to set up a summary model."),
            (.transcriptTooLong, "This transcript is longer than earmark accepts for a summary.",
             "Ask the person who runs earmark to raise its transcript limit."),
            (.other, "The summary failed.",
             "Tap Summarize to try again. If it keeps failing, tell the person who runs earmark."),
        ]
        for (reason, message, hint) in table {
            #expect(reason.message == message)
            #expect(reason.hint == hint)
        }
    }

    @Test func failureFromFailedJob() {
        let job = EarmarkJob(jobID: TestEnv.jobID, kind: .summary, status: .failed, error: doesNotFit)
        let f = SummaryFailure(job: job)
        #expect(f?.reason == .doesNotFit)
        #expect(Array((f?.detail ?? "").unicodeScalars) == Array(doesNotFit.unicodeScalars))
    }

    @Test func failureFromSkippedJobWithoutError() {
        let f = SummaryFailure(job: EarmarkJob(jobID: TestEnv.jobID, kind: .summary, status: .skipped))
        #expect(f?.reason == .other)
        #expect(f?.detail == "skipped")
    }

    @Test func noFailureForOtherStatuses() {
        for status: JobStatus in [.done, .queued, .running, .unknown("paused")] {
            #expect(SummaryFailure(job: EarmarkJob(jobID: TestEnv.jobID, status: status, error: cutOff)) == nil)
        }
    }

    private func error(_ status: Int, _ detail: String, headers: HTTPHeaders = HTTPHeaders()) -> EarmarkError {
        let body = try! JSONSerialization.data(withJSONObject: ["detail": detail])
        return EarmarkError(response: HTTPResponse(status: status, headers: headers, body: body))
    }

    @Test func notConfiguredSubmitMapsToReason() {
        let e = EarmarkError(status: 503, detail: "summaries are not configured on this server (EARMARK_LLM_BACKEND)",
                             reason: .summariesNotConfigured)
        let f = SummaryFailure(submitError: e)
        #expect(f?.reason == .notConfigured)
        #expect(f?.reason.message == "Summaries are not set up on earmark.")
    }

    @Test func unavailableSubmitIsNotASummaryFailure() {
        #expect(SummaryFailure(submitError: error(503, "the job store is unavailable; try again shortly")) == nil)
    }

    @Test func serverTranscriptCapIsTooLong() {
        let e422 = error(422, "transcript is too long (at most 400000 characters on this server; EARMARK_LLM_MAX_TRANSCRIPT_CHARS)")
        let e413 = error(413, "the request body is larger than 5 MB, the most a transcript at the server's cap can take (EARMARK_LLM_MAX_TRANSCRIPT_CHARS)")
        #expect(SummaryFailure(submitError: e422)?.reason == .transcriptTooLong)
        #expect(SummaryFailure(submitError: e413)?.reason == .transcriptTooLong)
    }

    @Test func otherSubmitErrorsAreNil() {
        struct Boom: Error {}
        #expect(SummaryFailure(submitError: error(401, "bad token")) == nil)
        #expect(SummaryFailure(submitError: error(415, "send JSON")) == nil)
        #expect(SummaryFailure(submitError: error(422, "unknown field 'x' (allowed: transcript, instructions)")) == nil)
        #expect(SummaryFailure(submitError: EarmarkError(noResponse: Boom())) == nil)
    }

    @Test func summariesNotConfiguredIsDistinct() {
        let all: [EarmarkError.Reason] = [.unauthorized, .notFound, .conflict, .gone, .tooLarge,
                                          .unsupportedMediaType, .rejected, .unavailable(retryAfter: nil),
                                          .noResponse, .unexpectedResponse, .other(status: 503)]
        for r in all { #expect(r != .summariesNotConfigured) }
    }
}
