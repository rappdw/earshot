import Foundation
import Testing
import EarshotCore

struct MacSummarizerTests {
    private let id = TestEnv.jobID

    private func jobPath(_ suffix: String = "") -> String { "/v1/jobs/\(id.rawValue)" + suffix }

    private func scriptSuccess(_ h: MacTranscriberHarness, id: JobID = TestEnv.jobID, text: String = "## Summary\nWe agreed.") {
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: text))
        h.transport.enqueue(JobScript.deleted(id))
    }

    private func scriptResume(_ h: MacTranscriberHarness) {
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Resumed notes"))
        h.transport.enqueue(JobScript.deleted(id))
    }

    private func notes(_ folder: MeetingFolder) -> String? {
        try? String(contentsOf: folder.fileURL("notes.md"), encoding: .utf8)
    }

    @Test func summarizeFindsAContextMeetingByKey() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        let key = h.id(folder)
        let log = MacSummaryLog()
        scriptSuccess(h)
        let summarizer = h.macSummarizer(log: log)
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        #expect(h.calls == ["POST /v1/summaries", "GET " + jobPath(), "GET " + jobPath("/summary"), "DELETE " + jobPath()])
        let written = try #require(notes(folder))
        #expect(written.contains("We agreed."))
        #expect(log.notes == [key])
        #expect(log.statuses.allSatisfy { $0.key == key })
        #expect(log.statuses(of: key).last == SummaryStatus.none)
    }

    @Test func summarizeIgnoresABareFolderNameOfAContextMeeting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        await summarizer.summarize(folderName: folder.name)
        #expect(h.calls.isEmpty)
        #expect(log.statuses.isEmpty)
        #expect(notes(folder) == nil)
    }

    @Test func sameFolderNameInTwoContextsKeptApart() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let name = "2026-11-28_090000_same"
        var folders: [String: MeetingFolder] = [:]
        for (context, text) in [("business", "alpha words"), ("personal", "beta words")] {
            let parent = h.root.appendingPathComponent(context, isDirectory: true)
            let url = try LibraryFixtures.meeting(
                name, in: parent,
                record: LibraryFixtures.record(title: context, startedAt: "2026-11-28T09:00:00Z",
                                               endedAt: "2026-11-28T10:00:00Z", durationSec: 60),
                files: ["transcript.json": LibraryFixtures.transcriptJSON(segments: [("A", 1, text)]),
                        "transcript.md": Data("**[00:00:01] A:** \(text)\n".utf8)])
            folders[context] = MeetingFolder(url: url)
        }
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)

        scriptSuccess(h, text: "business notes")
        await summarizer.summarize(folderName: "business/" + name)
        await summarizer.waitForIdle()
        let business = try #require(folders["business"])
        let personal = try #require(folders["personal"])
        #expect(try #require(notes(business)).contains("business notes"))
        #expect(notes(personal) == nil)

        scriptSuccess(h, text: "personal notes")
        await summarizer.summarize(folderName: "personal/" + name)
        await summarizer.waitForIdle()
        #expect(try #require(notes(personal)).contains("personal notes"))
        #expect(try #require(notes(business)).contains("business notes"))

        let posts = h.transport.sent.filter { $0.request.method == .post }
        #expect(posts.count == 2)
        let first = String(decoding: posts[0].body ?? Data(), as: UTF8.self)
        let second = String(decoding: posts[1].body ?? Data(), as: UTF8.self)
        #expect(first.contains("alpha words") && !first.contains("beta words"))
        #expect(second.contains("beta words") && !second.contains("alpha words"))
        #expect(log.notes == ["business/" + name, "personal/" + name])
    }

    @Test func noRootMeansNoPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log, root: { nil })
        scriptResume(h)
        await summarizer.runPass()
        await summarizer.summarize(folderName: h.id(folder))
        await summarizer.waitForIdle()
        #expect(h.calls.isEmpty)
        #expect(log.statuses.isEmpty)
        #expect(notes(folder) == nil)
    }

    @Test func macPassLeavesCLISummaryStateAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "personal")
        try h.saveSummary(folder, .waiting, startedAt: nil)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        let before = try Data(contentsOf: folder.fileURL(".earmark-summary.json"))
        scriptResume(h)
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls.isEmpty)
        #expect(log.statuses.isEmpty)
        #expect(try Data(contentsOf: folder.fileURL(".earmark-summary.json")) == before)
    }

    @Test func tapResumesCLISummaryStateOnTheMac() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "personal")
        try h.saveSummary(folder, .waiting, startedAt: nil)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        scriptResume(h)
        await summarizer.summarize(folderName: h.id(folder))
        await summarizer.waitForIdle()
        #expect(h.calls == ["GET " + jobPath(), "GET " + jobPath("/summary"), "DELETE " + jobPath()])
        #expect(notes(folder)?.contains("Resumed notes") == true)
    }

    @Test func phonePassStillResumesCLISummaryState() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "personal")
        try h.saveSummary(folder, .waiting, startedAt: nil)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log, onlyAppJobs: false)
        scriptResume(h)
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["GET " + jobPath(), "GET " + jobPath("/summary"), "DELETE " + jobPath()])
        #expect(log.notes == [h.id(folder)])
    }

    @Test func macPassResumesAppSummaryState() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "personal")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        scriptResume(h)
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["GET " + jobPath(), "GET " + jobPath("/summary"), "DELETE " + jobPath()])
        #expect(log.notes == [h.id(folder)])
        #expect(notes(folder)?.contains("Resumed notes") == true)
    }

    @Test func macPassFinishesAnAppDeletingState() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try h.saveSummary(folder, .deleting, startedAt: FakeClock.defaultStart)
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["DELETE " + jobPath()])
    }

    @Test func clickWordingOnMac() async throws {
        // Every problem, on the Mac.
        #expect(SummaryProblem.transcriptUnreadable.hint(for: .mac) == "Click Summarize to try again.")
        #expect(SummaryProblem.unexpected.hint(for: .mac) == "Click Summarize to try again.")
        #expect(SummaryProblem.couldNotSave.hint(for: .mac) == "Free some space and click Summarize again.")
        #expect(SummaryProblem.transcriptEmpty.hint(for: .mac) == SummaryProblem.transcriptEmpty.hint)
        #expect(SummaryFailureReason.cutOff.hint(for: .mac)
                == "Ask the person who runs earmark to raise the summary length limit, then click Summarize again.")
        #expect(SummaryFailureReason.other.hint(for: .mac)
                == "Click Summarize to try again. If it keeps failing, tell the person who runs earmark.")
        let failure = SummaryFailure(reason: .cutOff, detail: "text <b>x</b>")
        #expect(SummaryProblem.earmark(failure).hint(for: .mac) == SummaryFailureReason.cutOff.hint(for: .mac))
        #expect(SummaryProblem.earmark(failure).displayLines(for: .mac)
                == ["The summary was cut off before the model finished.", "earmark said: text <b>x</b>",
                    SummaryFailureReason.cutOff.hint(for: .mac)])
        #expect(SummaryStatus.waitingForEarmark(.unreachable).text(for: .mac)
                == "Summary waiting for earmark. SoundMargin tries again every few minutes.")
        #expect(SummaryStatus.waitingForEarmark(.tokenRejected).text(for: .mac)
                == "Summary waiting for earmark. It did not accept the token.")
        #expect(SummaryStatus.waitingForEarmark(.unreachable).rowText(hasNotes: true, platform: .mac)
                == "Summary waiting for earmark. SoundMargin tries again every few minutes.")
        let panel = SummaryPanel(status: .waitingForEarmark(.unreachable), hasNotes: false, platform: .mac)
        #expect(panel.statusText == "Summary waiting for earmark. SoundMargin tries again every few minutes.")
        let failed = SummaryPanel(status: .failed(.unexpected), hasNotes: true, platform: .mac)
        #expect(failed.failureLines == ["Something went wrong.", "Click Summarize to try again."])
        #expect(failed.summarizeTitle == "Summarize again")

        // And as the summarizer reports it.
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        h.configured = false
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        await summarizer.summarize(folderName: h.id(folder))
        let shown = await summarizer.statuses()[h.id(folder)]
        let status = try #require(shown)
        guard case .failed(let problem) = status else {
            Issue.record("expected a failure")
            return
        }
        #expect(SummaryPanel(status: status, hasNotes: false, platform: .mac).failureLines.last == problem.hint(for: .mac))
        #expect(problem.hint(for: .mac).hasPrefix("Click"))
    }

    @Test func iPhoneWordingUnchanged() {
        let problems: [SummaryProblem] = [
            .transcriptUnreadable, .transcriptEmpty, .couldNotSave, .unexpected,
            .earmark(SummaryFailure(reason: .cutOff, detail: "d")),
            .earmark(SummaryFailure(reason: .other, detail: "")),
        ]
        for problem in problems {
            #expect(problem.hint(for: .iPhone) == problem.hint)
            #expect(problem.displayLines(for: .iPhone) == problem.displayLines)
        }
        for reason in SummaryFailureReason.allCases { #expect(reason.hint(for: .iPhone) == reason.hint) }
        #expect(SummaryProblem.unexpected.hint == "Tap Summarize to try again.")
        let statuses: [SummaryStatus] = [
            .none, .sending, .queued, .summarizing, .waitingForEarmark(.unreachable),
            .waitingForEarmark(.tokenRejected), .failed(.unexpected),
        ]
        for status in statuses {
            #expect(status.text(for: .iPhone) == status.text)
            #expect(status.rowText(hasNotes: true, platform: .iPhone) == status.rowText(hasNotes: true))
            #expect(SummaryPanel(status: status, hasNotes: true) == SummaryPanel(status: status, hasNotes: true, platform: .iPhone))
        }
        #expect(SummaryStatus.waitingForEarmark(.unreachable).text
                == "Summary waiting for earmark. SoundMargin tries again when you open it.")
    }
}
