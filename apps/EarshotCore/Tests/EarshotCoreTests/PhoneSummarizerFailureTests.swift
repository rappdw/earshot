import Foundation
import Testing
import EarshotCore

struct PhoneSummarizerFailureTests {
    private let id = TestEnv.jobID

    private func tap(_ h: SummaryHarness, _ folder: MeetingFolder,
                     policy: JobRunnerPolicy = JobRunnerPolicy()) async -> PhoneSummarizer {
        let summarizer = h.summarizer(policy: policy)
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        return summarizer
    }

    @Test(arguments: [
        ("the transcript and instructions do not fit the model's context (9000 > 8192)", SummaryFailureReason.doesNotFit),
        ("the summary was cut off after 512 tokens", SummaryFailureReason.cutOff),
        ("summaries are not configured on the worker", SummaryFailureReason.notConfigured),
        ("model server error", SummaryFailureReason.other),
    ])
    func jobFailureReasonsGetTheirHints(error: String, reason: SummaryFailureReason) async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "failed", kind: "summary", error: error))
        h.transport.enqueue(JobScript.deleted(id))
        _ = await tap(h, folder)
        let failure = SummaryFailure(reason: reason, detail: error)
        #expect(h.statuses(of: folder).last == .failed(.earmark(failure)))
        #expect(SummaryProblem.earmark(failure).displayLines == [reason.message, "earmark said: " + error, reason.hint])
        let saved = try #require(h.savedState(folder))
        #expect(saved.phase == .failed)
        #expect(h.calls.last == "DELETE /v1/jobs/\(id.rawValue)")
    }

    @Test func notConfiguredSubmitShowsHint() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let detail = "summaries are not configured on the worker (EARMARK_LLM_BACKEND is none)"
        h.transport.enqueue(JobScript.error(503, detail))
        _ = await tap(h, folder)
        #expect(h.statuses(of: folder).last
                == .failed(.earmark(SummaryFailure(reason: .notConfigured, detail: detail))))
        #expect(h.calls == ["POST /v1/summaries"])
    }

    @Test func tooLongSubmitShowsHint() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.error(413, "too big"))
        _ = await tap(h, folder)
        #expect(h.statuses(of: folder).last
                == .failed(.earmark(SummaryFailure(reason: .transcriptTooLong, detail: "too big"))))
    }

    @Test func otherEarmarkErrorUsesGenericHint() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.error(500, "boom"))
        _ = await tap(h, folder)
        let status = try #require(h.statuses(of: folder).last)
        #expect(status == .failed(.earmark(SummaryFailure(reason: .other, detail: "boom"))))
        guard case .failed(let problem) = status else { return }
        #expect(problem.hint == "Tap Summarize to try again. If it keeps failing, tell the person who runs earmark.")
    }

    @Test func emptySummaryIsAFailure() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "  \n"))
        h.transport.enqueue(JobScript.deleted(id))
        _ = await tap(h, folder)
        #expect(h.statuses(of: folder).last
                == .failed(.earmark(SummaryFailure(reason: .other, detail: "earmark returned an empty summary"))))
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
    }

    @Test func failurePersistsAcrossRelaunch() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "failed", kind: "summary", error: "the summary was cut off"))
        h.transport.enqueue(JobScript.deleted(id))
        _ = await tap(h, folder)
        let shown = try #require(h.statuses(of: folder).last)
        let callsBefore = h.calls.count

        let relaunched = h.summarizer()
        await relaunched.runPass()
        await relaunched.waitForIdle()
        #expect(await relaunched.statuses()[folder.name] == shown)
        #expect(h.calls.count == callsBefore)
    }

    @Test func summarizeAgainAfterFailureStartsOver() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .failed, failure: JobFailure(reason: .failed, detail: "old failure"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "queued", kind: "summary"))
        h.clock.failNextSleep(with: CancellationError())
        _ = await tap(h, folder)
        #expect(h.calls.filter { $0 == "POST /v1/summaries" }.count == 1)
        #expect(h.savedState(folder)?.phase == .waiting)
    }

    @Test func unreachableWaitsAndPassResumes() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))
        let summarizer = h.summarizer(policy: JobRunnerPolicy(maxPollRetries: 1))
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.statuses(of: folder).last == .waitingForEarmark(.unreachable))
        let saved = try #require(h.savedState(folder))
        #expect(saved.phase == .waiting)
        #expect(saved.jobID == id)

        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Notes"))
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls.suffix(3) == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)/summary",
                                      "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.notesEvents == [folder.name])
        #expect(h.statuses(of: folder).last == SummaryStatus.none)
    }

    @Test func tokenRejectionWaits() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.error(401, "bad token"))
        _ = await tap(h, folder)
        #expect(h.statuses(of: folder).last == .waitingForEarmark(.tokenRejected))
    }

    @Test func emptyTranscriptRefusedLocally() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting(transcriptMarkdown: "   \n  \n")
        _ = await tap(h, folder)
        #expect(h.statuses(of: folder) == [.failed(.transcriptEmpty)])
        #expect(h.transport.requests.isEmpty)
    }

    @Test func unreadableTranscript() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try Data([0x68, 0x69, 0xFF, 0x0A]).write(to: folder.fileURL("transcript.md"))
        _ = await tap(h, folder)
        #expect(h.statuses(of: folder) == [.failed(.transcriptUnreadable)])
        #expect(h.transport.requests.isEmpty)
    }

    @Test func logsCarryNoMeetingText() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let title = "Quarterly board review"
        let folder = try h.meeting(title: title)
        let secretDetail = "\(title) \(TestEnv.tokenText)"
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "failed", kind: "summary", error: secretDetail))
        h.transport.enqueue(JobScript.deleted(id))
        let summarizer = await tap(h, folder)
        // A success on the same meeting, with the DELETE refused so it is logged.
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Notes about \(title)"))
        h.transport.enqueue(JobScript.error(500, secretDetail))
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(h.notesEvents == [folder.name])

        // A deletion and a drain.
        let queue = EarmarkDeletionQueue(fileURL: PhoneMeetingsLocation.deletionQueue(root: h.root),
                                         clock: h.clock, logger: h.logger)
        try await queue.add([id])
        h.transport.enqueue(JobScript.error(409, secretDetail))
        let client = EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: h.transport)
        _ = await queue.drain(using: client)

        let entries = h.sink.entries
        #expect(!entries.isEmpty)
        for entry in entries {
            for needle in [title, folder.name, secretDetail, TestEnv.tokenText, id.rawValue, "Notes about"] {
                #expect(!entry.message.contains(needle))
            }
        }
    }
}
