import Foundation
import Testing
import EarshotCore

struct MacMeetingMoveJobsTests {
    private let id = TestEnv.jobID

    private func jobPath(_ suffix: String = "") -> String { "/v1/jobs/\(id.rawValue)" + suffix }

    private func exists(_ folder: MeetingFolder) -> Bool { FileManager.default.fileExists(atPath: folder.url.path) }

    private func scriptSummaryResume(_ h: MacTranscriberHarness) {
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Resumed notes"))
        h.transport.enqueue(JobScript.deleted(id))
    }

    /// A call meeting with only a transcript.md, so both the transcriber and the
    /// summarizer have something to do for it.
    private func busyMeeting(_ h: MacTranscriberHarness, context: String?) throws -> MeetingFolder {
        let folder = try h.callMeeting(context: context)
        try Data("# Transcript\n\n**[00:00:01] ROOM:** we agreed the budget\n".utf8)
            .write(to: folder.fileURL("transcript.md"))
        return folder
    }

    /// After a refusal, a pass starts the transcriber's upload again and a tap
    /// starts the summarizer's job: neither key is still reserved.
    private func expectReleased(_ h: MacTranscriberHarness, transcriber: MacTranscriber,
                                summarizer: PhoneSummarizer, key: String) async throws {
        let uploadsBefore = h.calls.filter { $0 == "POST /v1/calls" }.count
        let summariesBefore = h.calls.filter { $0 == "POST /v1/summaries" }.count
        try h.scriptCallDone()
        await h.settle(transcriber)
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == uploadsBefore + 1)
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "Notes"))
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.summarize(folderName: key)
        await summarizer.waitForIdle()
        #expect(h.calls.filter { $0 == "POST /v1/summaries" }.count == summariesBefore + 1)
    }

    private struct WriteFailed: Error {}

    /// A move that fails after the reservations are taken ends all four of them:
    /// the old key (the meeting is still there) and the new key (the meeting is
    /// put there by hand afterwards).
    private func expectFailureReleases(_ steps: [RenameScript.Step], writeFails: Bool,
                                       error: MacMeetingMoveError, atNewKey: Bool) async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try busyMeeting(h, context: nil)
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        let script = RenameScript(steps)
        var failingWrite: (@Sendable (MeetingFolder, MeetingRecord) throws -> Void)?
        if writeFails { failingWrite = { _, _ in throw WriteFailed() } }
        let mover = h.macMover(
            transcriber: transcriber, summarizer: summarizer,
            renameItem: { script.run($0, $1) }, writeRecord: failingWrite)
        await #expect(throws: error) { try await mover.move(key: folder.name, to: .context(.business)) }
        #expect(exists(folder))
        var key = folder.name
        if atNewKey {
            key = "business/" + folder.name
            try FileManager.default.moveItem(at: folder.url, to: h.root.appendingPathComponent(key))
        }
        try await expectReleased(h, transcriber: transcriber, summarizer: summarizer, key: key)
    }

    @Test func failuresAfterReservingEndEveryReservation() async throws {
        for atNewKey in [false, true] {
            try await expectFailureReleases([.fail(EXDEV)], writeFails: false, error: .otherVolume, atNewKey: atNewKey)
            try await expectFailureReleases([.fail(EIO)], writeFails: false, error: .couldNotMove, atNewKey: atNewKey)
            try await expectFailureReleases([.fail(ENOENT)], writeFails: false, error: .notFound, atNewKey: atNewKey)
            try await expectFailureReleases([], writeFails: true, error: .couldNotMove, atNewKey: atNewKey)
        }
    }

    // MARK: Refusals while a job runs

    @Test func refusedWhileTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: "business")
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        let mover = h.macMover(transcriber: transcriber, summarizer: summarizer)
        await transcriber.runPass()
        await gate.waitForRequest()
        let key = h.id(folder)
        await #expect(throws: MacMeetingMoveError.beingTranscribed) {
            try await mover.move(key: key, to: .context(.personal))
        }
        #expect(exists(folder))
        #expect(h.folder("personal/" + folder.name) == nil)
        // Let the held job finish so the meeting is free.
        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await transcriber.waitForIdle()
        let moved = try await mover.move(key: key, to: .context(.personal))
        #expect(moved.newKey == "personal/" + folder.name)
        #expect(!exists(folder))
    }

    @Test func refusedWhileSummarizing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try busyMeeting(h, context: "business")
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let gate = GatedTransport()
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog(), transport: gate)
        let mover = h.macMover(transcriber: transcriber, summarizer: summarizer)
        await summarizer.runPass()
        await gate.waitForRequest()
        let key = h.id(folder)
        await #expect(throws: MacMeetingMoveError.beingSummarized) {
            try await mover.move(key: key, to: .context(.personal))
        }
        #expect(exists(folder))
        await summarizer.forget(folderName: key)
        // The transcriber's two reservations were released.
        try h.scriptCallDone()
        await h.settle(transcriber)
        #expect(h.calls.contains("POST /v1/calls"))
    }

    @Test func refusedWhenNewKeyIsBusy() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let fm = FileManager.default
        let there = try h.callMeeting(context: "personal")
        try h.save(there, slot: "call", key: try h.callKey(there), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        let mover = h.macMover(transcriber: transcriber, summarizer: summarizer)
        await transcriber.runPass()
        await gate.waitForRequest()
        // The same-named meeting appears in business while the personal one is gone from disk
        // (a task still holds its key).
        let here = h.root.appendingPathComponent("business").appendingPathComponent(there.name)
        try fm.copyItem(at: there.url, to: here)
        try fm.removeItem(at: there.url)
        await #expect(throws: MacMeetingMoveError.beingTranscribed) {
            try await mover.move(key: "business/" + there.name, to: .context(.personal))
        }
        #expect(fm.fileExists(atPath: here.path))
        // The old key's reservation was ended: a pass polls the business copy's saved job.
        let before = gate.requests.count
        await transcriber.runPass()
        var polled = false
        for _ in 0..<1_000_000 where !polled {
            polled = gate.requests.count > before
            await Task.yield()
        }
        #expect(polled)
    }

    @Test func refusalsEndEveryReservation() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try busyMeeting(h, context: nil)
        let blocker = h.root.appendingPathComponent("business").appendingPathComponent(folder.name)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: false)
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        let mover = h.macMover(transcriber: transcriber, summarizer: summarizer)
        await #expect(throws: MacMeetingMoveError.nameTaken) {
            try await mover.move(key: folder.name, to: .context(.business))
        }
        try await expectReleased(h, transcriber: transcriber, summarizer: summarizer, key: folder.name)
    }

    @Test func successEndsEveryReservation() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try busyMeeting(h, context: nil)
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog())
        let mover = h.macMover(transcriber: transcriber, summarizer: summarizer)
        let moved = try await mover.move(key: folder.name, to: .context(.business))
        try await expectReleased(h, transcriber: transcriber, summarizer: summarizer, key: moved.newKey)
    }

    // MARK: Saved jobs follow the folder

    @Test func savedTranscriptionResumesAtNewKey() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting(context: nil)
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .waiting)
        let transcriber = h.transcriber()
        let mover = h.macMover(transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog()))
        let moved = try await mover.move(key: folder.name, to: .context(.business))
        h.transport.enqueue(CallScript.job(id, "done"))
        h.transport.enqueue(try CallScript.transcript(id))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(transcriber)
        #expect(h.calls == ["GET " + jobPath(), "GET " + jobPath("/transcript"), "DELETE " + jobPath()])
        let there = try #require(h.folder(moved.newKey))
        #expect(h.exists(there, "transcript.json"))
        #expect(h.statuses(of: moved.newKey).last == .done)
        #expect(h.statuses(of: folder.name).isEmpty)
    }

    @Test func requestedTranscriptionContinuesAtNewKeyAfterMove() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall(context: nil)
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        // Asked for while no earmark is configured: only the in-memory request exists,
        // no job state on disk.
        h.configured = false
        await transcriber.transcribe(id: folder.name)
        #expect(await transcriber.isRequested(id: folder.name))
        #expect(h.earmarkFile(folder) == nil)
        let mover = h.macMover(transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog()))
        let moved = try await mover.move(key: folder.name, to: .context(.business))
        #expect(await transcriber.isRequested(id: moved.newKey))
        #expect(await transcriber.isRequested(id: folder.name) == false)

        h.configured = true
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
        await h.settle(transcriber)
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        let there = try #require(h.folder(moved.newKey))
        #expect(h.exists(there, "transcript.json"))
        #expect(h.statuses(of: moved.newKey).last == .done)
    }

    @Test func cliJobLeftToCliAfterMove() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall(context: nil)
        let cli: [String: Any] = ["jobs": ["call": ["job_id": id.rawValue, "key": "k",
                                                    "submitted_at": "2026-11-28T10:00:00+01:00"]]]
        let bytes = try JSONSerialization.data(withJSONObject: cli)
        try bytes.write(to: folder.fileURL(".earmark.json"))
        let transcriber = h.transcriber()
        let mover = h.macMover(transcriber: transcriber, summarizer: h.macSummarizer(log: MacSummaryLog()))
        let moved = try await mover.move(key: folder.name, to: .context(.business))
        await h.settle(transcriber)
        #expect(h.calls.isEmpty)
        let there = try #require(h.folder(moved.newKey))
        #expect(try Data(contentsOf: there.fileURL(".earmark.json")) == bytes)
        #expect(await transcriber.items().isEmpty)
    }

    @Test func savedSummaryResumesAtNewKey() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: nil)
        try h.saveSummary(folder, .waiting, startedAt: FakeClock.defaultStart)
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        let mover = h.macMover(transcriber: h.transcriber(), summarizer: summarizer)
        let moved = try await mover.move(key: folder.name, to: .context(.business))
        scriptSummaryResume(h)
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(h.calls == ["GET " + jobPath(), "GET " + jobPath("/summary"), "DELETE " + jobPath()])
        #expect(log.notes == [moved.newKey])
        let there = try #require(h.folder(moved.newKey))
        let notes = try String(contentsOf: there.fileURL("notes.md"), encoding: .utf8)
        #expect(notes.contains("Resumed notes"))
    }

    @Test func heldSummaryStatusFollows() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.transcribedMeeting(context: nil)
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let log = MacSummaryLog()
        let summarizer = h.macSummarizer(log: log)
        await summarizer.summarize(folderName: folder.name)
        await summarizer.waitForIdle()
        #expect(log.statuses(of: folder.name).last == .waitingForEarmark(.unreachable))
        let mover = h.macMover(transcriber: h.transcriber(), summarizer: summarizer)
        let moved = try await mover.move(key: folder.name, to: .context(.business))
        #expect(log.statuses(of: folder.name).last == SummaryStatus.none)
        #expect(log.statuses(of: moved.newKey).last == .waitingForEarmark(.unreachable))
    }
}
