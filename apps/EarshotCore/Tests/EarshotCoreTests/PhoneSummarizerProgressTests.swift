import Foundation
import Testing
@testable import EarshotCore

/// Each progress mapping is checked where nothing else could have set the same
/// status first, with exact status logs.
struct PhoneSummarizerProgressTests {
    private let id = TestEnv.jobID
    private static let boom = SummaryStatus.failed(.earmark(SummaryFailure(reason: .other, detail: "boom")))

    private func finishPass(_ h: SummaryHarness) async {
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
    }

    @Test func sendingShownFirst() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.error(500, "boom"))
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(h.statuses(of: folder) == [.sending, Self.boom])
    }

    @Test func acceptedQueuedShowsQueued() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "queued", kind: "summary"))
        h.clock.failNextSleep(with: CancellationError())
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(h.statuses(of: folder) == [.sending, .queued])
    }

    @Test func runningShowsSummarizing() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "running", kind: "summary"))
        h.clock.failNextSleep(with: CancellationError())
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(h.statuses(of: folder) == [.sending, .queued, .summarizing])
    }

    @Test func doneJobViewShowsSummarizing() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.error(500, "boom"))
        await finishPass(h)
        #expect(h.statuses(of: folder) == [.summarizing, Self.boom])
    }

    @Test func fetchPhaseShowsSummarizing() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .done)
        h.transport.enqueue(JobScript.error(500, "boom"))
        await finishPass(h)
        #expect(h.statuses(of: folder) == [.summarizing, Self.boom])
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)/summary"])
    }

    @Test func retryingChangesNothing() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))
        h.transport.enqueue(JobScript.job(id, "running", kind: "summary"))
        h.transport.enqueue(JobScript.error(500, "boom"))
        await finishPass(h)
        #expect(h.statuses(of: folder) == [.summarizing, Self.boom])
    }

    private func progress(_ phase: JobPhase, status: JobStatus? = nil,
                          retrying: EarmarkError? = nil) -> JobProgress {
        JobProgress(phase: phase, jobID: id, status: status, stage: nil, elapsed: 0, retries: 0,
                    retrying: retrying, resubmits: 0)
    }

    /// Every branch of the mapping, including the two a run never reports.
    @Test func mappingOfEachReport() {
        let blip = EarmarkError(status: nil, detail: "x")
        #expect(PhoneSummarizer.status(for: progress(.submitting)) == .sending)
        #expect(PhoneSummarizer.status(for: progress(.waiting)) == .queued)
        #expect(PhoneSummarizer.status(for: progress(.waiting, status: .queued)) == .queued)
        #expect(PhoneSummarizer.status(for: progress(.waiting, status: .unknown("later"))) == .queued)
        #expect(PhoneSummarizer.status(for: progress(.waiting, status: .running)) == .summarizing)
        #expect(PhoneSummarizer.status(for: progress(.waiting, status: .done)) == .summarizing)
        #expect(PhoneSummarizer.status(for: progress(.done)) == .summarizing)
        #expect(PhoneSummarizer.status(for: progress(.deleting)) == nil)
        #expect(PhoneSummarizer.status(for: progress(.failed)) == nil)
        for phase in JobPhase.allCases {
            #expect(PhoneSummarizer.status(for: progress(phase, status: .running, retrying: blip)) == nil)
        }
    }

    /// Every row of the thrown-error table (5.4), including the ones a run cannot reach.
    @Test func classificationOfEachThrownError() {
        #expect(PhoneSummarizer.classify(CancellationError()) == nil)
        #expect(PhoneSummarizer.classify(EarmarkError(status: 401, detail: "bad token"))
                == .waitingForEarmark(.tokenRejected))
        #expect(PhoneSummarizer.classify(EarmarkError(status: nil, detail: "offline"))
                == .waitingForEarmark(.unreachable))
        #expect(PhoneSummarizer.classify(EarmarkError(status: 502, detail: "gateway"))
                == .waitingForEarmark(.unreachable))
        #expect(PhoneSummarizer.classify(EarmarkError(status: 413, detail: "big"))
                == .failed(.earmark(SummaryFailure(reason: .transcriptTooLong, detail: "big"))))
        #expect(PhoneSummarizer.classify(EarmarkError(status: 500, detail: "boom"))
                == .failed(.earmark(SummaryFailure(reason: .other, detail: "boom"))))
        #expect(PhoneSummarizer.classify(EarmarkRequestError.emptyTranscript) == .failed(.transcriptEmpty))
        #expect(PhoneSummarizer.classify(EarmarkRequestError.emptyInstructions) == .failed(.unexpected))
        #expect(PhoneSummarizer.classify(JobRunnerError.notFinished(.failed)) == .failed(.unexpected))
        #expect(PhoneSummarizer.classify(CocoaError(.fileWriteUnknown)) == .failed(.couldNotSave))
    }
}
