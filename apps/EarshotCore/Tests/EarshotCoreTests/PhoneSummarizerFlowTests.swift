import Foundation
import Testing
import EarshotCore

struct PhoneSummarizerFlowTests {
    private let id = TestEnv.jobID

    private func jobURL(_ suffix: String = "") -> String { "/v1/jobs/\(id.rawValue)" + suffix }

    @Test func tapSubmitsTranscriptWithDefaultInstructions() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "queued", kind: "summary"))
        h.clock.failNextSleep(with: CancellationError())   // ends the poll after the first view
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()

        let first = try #require(h.transport.sent.first)
        #expect(first.request.method == .post)
        #expect(first.request.url.path == "/v1/summaries")
        let body = try #require(first.body)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["transcript"] as? String == SummaryHarness.defaultTranscript)
        #expect(object["instructions"] as? String == SummaryInstructions.default)
        let saved = try #require(h.savedState(folder))
        #expect(saved.key == RequestKey.summary(transcript: SummaryHarness.defaultTranscript,
                                                instructions: SummaryInstructions.default))
        #expect(saved.phase == .waiting)
        #expect(saved.jobID == id)
    }

    @Test func passNeverStartsASummary() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        try h.meeting()
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.transport.requests.isEmpty)
        #expect(h.statuses.isEmpty)
        #expect(await summarizer.statuses().isEmpty)
    }

    @Test func noTranscriptNoSummary() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting(transcribed: false)
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(h.transport.requests.isEmpty)
        #expect(h.statuses.isEmpty)
        #expect(!h.stateFileExists(folder))
    }

    @Test func unknownFolderSendsNothing() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let summarizer = h.summarizer()
        for name in ["", "..", "nothing-here", "a/b"] {
            await summarizer.summarize(folderName: name)
        }
        #expect(h.transport.requests.isEmpty)
        #expect(h.statuses.isEmpty)
    }

    @Test func notConfiguredShowsUnexpected() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.configured = false
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        #expect(h.statuses(of: folder) == [.failed(.unexpected)])
        #expect(h.transport.requests.isEmpty)
    }

    @Test func successWritesNotesThenDeletesJob() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let notesURL = folder.fileURL("notes.md")
        let notesExistedAtDelete = SeenFlag()
        let summaryBody = JobScript.body(["job_id": id.rawValue, "text": "## Summary\nWe agreed.", "model": "m1"])
        let jobID = id
        h.transport.setHandler { request in
            switch request.method {
            case .post: return JobScript.accepted(jobID)
            case .delete:
                notesExistedAtDelete.record(FileManager.default.fileExists(atPath: notesURL.path))
                return JobScript.deleted(jobID)
            default:
                if request.url.path.hasSuffix("/summary") { return .json(200, summaryBody) }
                return JobScript.job(jobID, "done", kind: "summary")
            }
        }
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()

        let expected = try NotesFile.render(EarmarkSummary(model: "m1", text: "## Summary\nWe agreed."),
                                            generatedAt: MeetingTime.isoSeconds(h.clock.now(), timeZone: SummaryHarness.utc))
        let written = try String(contentsOf: notesURL, encoding: .utf8)
        #expect(written == expected)
        #expect(notesExistedAtDelete.recorded == true)
        #expect(!h.stateFileExists(folder))
        #expect(h.statuses(of: folder).last == SummaryStatus.none)
        #expect(h.notesEvents == [folder.name])
        #expect(h.calls.last == "DELETE " + jobURL())
        #expect(await summarizer.statuses()[folder.name] == nil)
    }

    @Test func relaunchResumesTheSameJob() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Notes"))
        h.transport.enqueue(JobScript.deleted(id))
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["GET " + jobURL(), "GET " + jobURL("/summary"), "DELETE " + jobURL()])
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
        #expect(h.notesEvents == [folder.name])
        #expect(!h.stateFileExists(folder))
    }

    @Test func staleStateIsNotResumed() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting, key: "another-key")
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.transport.requests.isEmpty)
        #expect(h.statuses.isEmpty)
        #expect(h.savedState(folder)?.key == "another-key")
    }

    @Test func deletingStateIsFinishedByAPass() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .deleting)
        h.transport.enqueue(JobScript.deleted(id))
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["DELETE " + jobURL()])
        #expect(!h.stateFileExists(folder))
        #expect(h.statuses.isEmpty)
        #expect(h.notesEvents.isEmpty)
    }

    @Test func deletingStateWithAStaleKeyIsStillOnlyDeleted() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .deleting, key: "another-key")
        h.transport.enqueue(JobScript.deleted(id))
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["DELETE " + jobURL()])
        #expect(!h.stateFileExists(folder))
    }

    @Test func notesWriteFailureKeepsJobForRetry() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        // A directory named notes.md that holds a file cannot be replaced.
        let blocker = folder.fileURL("notes.md")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocker.appendingPathComponent("keep"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Notes"))
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()

        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(h.savedState(folder)?.phase == .done)
        #expect(!h.calls.contains { $0.hasPrefix("DELETE") })
        #expect(h.notesEvents.isEmpty)

        try FileManager.default.removeItem(at: blocker)
        let callsBefore = h.calls.count
        h.transport.enqueue(JobScript.summary(id, text: "Notes"))
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        let second = Array(h.calls.dropFirst(callsBefore))
        #expect(second == ["GET " + jobURL("/summary"), "DELETE " + jobURL()])
        #expect(FileManager.default.fileExists(atPath: blocker.path))
        #expect(h.notesEvents == [folder.name])
        #expect(!h.stateFileExists(folder))
    }

    @Test func summarizeAgainReplacesNotes() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try Data("old notes".utf8).write(to: folder.fileURL("notes.md"))
        h.scriptSuccess(text: "New notes")
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(h.calls.first == "POST /v1/summaries")
        let text = try #require(try folder.readNotes())
        #expect(text.hasPrefix("New notes\n"))
        #expect(!text.contains("old notes"))
    }

    @Test func tapWhileBusyDoesNothing() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let gate = GatedTransport()
        let summarizer = h.summarizer(transport: gate)
        await summarizer.summarize(folderName: folder.name)
        await gate.waitForRequest()
        await summarizer.summarize(folderName: folder.name)
        #expect(gate.requests.count == 1)
        await summarizer.forget(folderName: folder.name)
    }

    @Test func forgetStopsSummary() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        let before = try #require(h.savedState(folder))
        let gate = GatedTransport()
        let summarizer = h.summarizer(transport: gate)
        await summarizer.runPass()
        await gate.waitForRequest()
        gate.release(with: JobScript.job(id, "running", kind: "summary"))
        await gate.waitForRequest()   // the next poll is in flight, and `.summarizing` is shown
        #expect(await h.waitForStatus(.summarizing, of: folder))
        #expect(h.statuses(of: folder) == [.summarizing])

        await summarizer.forget(folderName: folder.name)
        #expect(await summarizer.hasWork == false)
        #expect(await summarizer.statuses()[folder.name] == nil)
        #expect(h.statuses(of: folder).last == SummaryStatus.none)
        #expect(gate.requests.count == 2)
        #expect(h.savedState(folder) == before)
    }

    @Test func heldLocalFailureIsStillShownAfterAPass() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting(transcriptMarkdown: "   \n  \n")
        let summarizer = h.summarizer()
        await summarizer.summarize(folderName: folder.name)
        #expect(await summarizer.statuses()[folder.name] == .failed(.transcriptEmpty))
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(await summarizer.statuses()[folder.name] == .failed(.transcriptEmpty))
        #expect(h.statuses(of: folder) == [.failed(.transcriptEmpty)])
        #expect(h.transport.requests.isEmpty)
    }
}
