import Foundation
import Testing
import EarshotCore

struct MacMeetingDetailTranscribeAgainTests {
    private func load(_ h: MacTranscriberHarness, _ folder: MeetingFolder) throws -> MacMeetingDetail {
        try #require(MacMeetingDetail.load(key: h.id(folder), root: h.root, timeZone: MacTranscriberHarness.utc))
    }

    @Test func offeredForAnOldCall() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let detail = try load(h, folder)
        #expect(detail.transcribeAgain == .offered)
        #expect(!detail.summaryIsFromEarlierTranscript)
        #expect(detail.canSummarize)
    }

    @Test func notOfferedForAMixCall() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json"))
            .write(to: folder.fileURL("transcript.json"))
        #expect(try load(h, folder).transcribeAgain == .notOffered)
    }

    @Test func notOfferedWithoutOrWithBrokenTranscripts() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let none = try h.callMeeting(title: "None")
        let broken = try h.callMeeting(title: "Broken")
        try Data("{ nope".utf8).write(to: broken.fileURL("transcript.json"))
        let inPerson = try h.inPersonMeeting()
        try h.oldCallTranscript(inPerson)
        #expect(try load(h, none).transcribeAgain == .notOffered)
        #expect(try load(h, broken).transcribeAgain == .notOffered)
        #expect(try load(h, inPerson).transcribeAgain == .notOffered)
    }

    @Test func requestedState() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        let detail = try load(h, folder)
        #expect(detail.transcribeAgain == .requested)
        #expect(!detail.summaryIsFromEarlierTranscript)
    }

    @Test func canSummarizeFollowsTheState() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        #expect(try load(h, folder).canSummarize)
        try h.requestTranscribeAgain(folder)
        #expect(try !load(h, folder).canSummarize)
        let plain = try h.callMeeting(title: "Plain")
        #expect(try !load(h, plain).canSummarize)
    }

    @Test func failedRequestStillShowsTheOldTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let before = try load(h, folder).transcript.displayText
        try h.requestTranscribeAgain(folder)
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("failed", error: "bad"))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let detail = try load(h, folder)
        guard case .page = detail.transcript else {
            Issue.record("expected the old transcript as a page")
            return
        }
        #expect(detail.transcript.displayText == before)
        #expect(detail.transcribeAgain == .requested)
    }

    @Test func summaryLineUntilSummarizedAgain() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall(notes: "## Summary\n- Budget agreed\n")
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        let key = h.id(folder)
        let after = try load(h, folder)
        #expect(after.summaryIsFromEarlierTranscript)
        #expect(after.transcribeAgain == .notOffered)
        #expect(after.canSummarize)
        // Summarize again rewrites notes.md and the line goes.
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(text: "Fresh notes"))
        h.transport.enqueue(JobScript.deleted())
        let summarizer = h.macSummarizer(log: MacSummaryLog(), transport: h.transport)
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        let notes = try #require(h.bytes(folder, "notes.md"))
        #expect(String(decoding: notes, as: UTF8.self).contains("Fresh notes"))
        #expect(try !load(h, folder).summaryIsFromEarlierTranscript)
    }
}
