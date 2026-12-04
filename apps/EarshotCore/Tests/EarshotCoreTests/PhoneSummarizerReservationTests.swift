import Foundation
import Testing
import EarshotCore

struct PhoneSummarizerReservationTests {
    private let id = TestEnv.jobID

    private func scriptSuccess(_ h: MacTranscriberHarness) {
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "## Summary\nWe agreed."))
        h.transport.enqueue(JobScript.deleted(id))
    }

    @Test func reserveFailsWhileTaskRuns() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let gate = GatedTransport()
        let summarizer = h.macSummarizer(log: MacSummaryLog(), transport: gate)
        await summarizer.runPass()
        await gate.waitForRequest()
        let key = h.id(folder)
        #expect(await summarizer.reserve(folderName: key) == false)
        #expect(await summarizer.reserve(folderName: "business/another") == true)
        await summarizer.forget(folderName: key)
        #expect(await summarizer.reserve(folderName: key) == true)
    }

    @Test func reserveIsIdempotentAndEndIsANoOpWithoutOne() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        await summarizer.endReservation(folderName: "x")
        #expect(await summarizer.reserve(folderName: "x"))
        #expect(await summarizer.reserve(folderName: "x"))
    }

    @Test func summarizeIgnoresReserved() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        let key = h.id(folder)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        #expect(await summarizer.reserve(folderName: key))
        scriptSuccess(h)
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        #expect(h.calls.isEmpty)
        #expect(log.statuses.isEmpty)
        // Another key is not affected.
        let other = try h.transcribedMeeting(context: "personal")
        await summarizer.summarize(folderName: h.id(other))
        await summarizer.waitForIdle()
        #expect(h.calls.first == "POST /v1/summaries")
    }

    @Test func passSkipsReserved() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        #expect(await summarizer.reserve(folderName: h.id(folder)))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Resumed notes"))
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls.isEmpty)
    }

    @Test func passKeepsAReservedKeysShownStatus() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        let key = h.id(folder)
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        #expect(await summarizer.statuses()[key] == .waitingForEarmark(.unreachable))
        #expect(await summarizer.reserve(folderName: key))
        // The folder is gone from the scan, as in the middle of a move.
        try FileManager.default.moveItem(at: folder.url, to: h.root.appendingPathComponent("elsewhere-" + folder.name))
        await summarizer.runPass()
        #expect(await summarizer.statuses()[key] == .waitingForEarmark(.unreachable))
    }

    @Test func endLetsPassResume() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: "business")
        let key = h.id(folder)
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        #expect(await summarizer.reserve(folderName: key))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Resumed notes"))
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.runPass()
        #expect(h.calls.isEmpty)
        await summarizer.endReservation(folderName: key)
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls.count == 3)
        #expect(log.notes == [key])
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        // A tap works again after the reservation ended.
        #expect(h.calls.count > 3 || !h.transport.requests.isEmpty)
    }

    @Test func movedCarriesStatus() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: nil)
        let key = h.id(folder)
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        #expect(log.statuses(of: key).last == .waitingForEarmark(.unreachable))
        await summarizer.moved(from: key, to: "business/" + key)
        #expect(log.statuses(of: key).last == SummaryStatus.none)
        #expect(log.statuses(of: "business/" + key).last == .waitingForEarmark(.unreachable))
        let shown = await summarizer.statuses()
        #expect(shown[key] == nil)
        #expect(shown["business/" + key] == .waitingForEarmark(.unreachable))
    }

    @Test func movedWithNothingShownIsQuiet() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        await summarizer.moved(from: "a", to: "business/a")
        #expect(log.statuses.isEmpty)
    }
}
