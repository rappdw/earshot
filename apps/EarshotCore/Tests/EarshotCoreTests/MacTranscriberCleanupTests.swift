import Foundation
import Testing
import EarshotCore

struct MacTranscriberCleanupTests {
    private let id = TestEnv.jobID
    private let other = JobScript.otherID

    // MARK: A transcript written meanwhile

    @Test func transcriptWrittenMeanwhileIsKept() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let target = folder.fileURL("transcript.json")
        let server = JobScript.Happy()
        h.transport.setHandler { request in
            if request.url.path.hasSuffix("/transcript") { try Data("cli".utf8).write(to: target) }
            return try server.handle(request)
        }
        await h.settle(h.transcriber())
        #expect(try Data(contentsOf: target) == Data("cli".utf8))
        #expect(h.calls.contains("DELETE /v1/jobs/\(id.rawValue)"))
        #expect(h.notices.isEmpty)
        #expect(h.statuses(of: folder).last == .done)
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(!h.exists(folder, "transcript.md"))
    }

    @Test func stateRemovedMidPollStillDeletes() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let state = folder.fileURL(".earmark.json")
        let server = JobScript.Happy()
        let counter = CallCounter()
        h.transport.setHandler { request in
            if request.method == .get, !request.url.path.hasSuffix("/transcript"), counter.bump("poll") == 1 {
                try? FileManager.default.removeItem(at: state)
            }
            return try server.handle(request)
        }
        await h.settle(h.transcriber())
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.calls.contains("DELETE /v1/jobs/\(id.rawValue)"))
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func otherSlotJobsAreQueuedAndCleared() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let cli: [String: Any] = ["jobs": ["far": ["job_id": other.rawValue, "key": "0123456789abcdef",
                                                   "submitted_at": "2026-11-28T10:00:00+01:00"]]]
        try JSONSerialization.data(withJSONObject: cli).write(to: folder.fileURL(".earmark.json"))
        let server = CallScript.Happy()
        h.transport.setHandler { try server.handle($0) }
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.exists(folder, "transcript.json"))
        #expect(!h.exists(folder, ".earmark.json"))
        let queued = await h.deletions.pending()
        #expect(queued == [other])

        await h.settle(transcriber)
        #expect(h.calls.contains("DELETE /v1/jobs/\(other.rawValue)"))
        let left = await h.deletions.pending()
        #expect(left.isEmpty)
    }

    // MARK: Superseded and orphaned jobs

    @Test func changedGlossaryQueuesTheOldJob() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let old = EarshotSettings(glossary: "old words")
        try h.save(folder, slot: "call", key: try h.callKey(folder, settings: old), phase: .waiting)
        h.settings = EarshotSettings(glossary: "new words")
        let oldAnswer = Answer()
        let server = CallScript.Happy()
        let oldPath = "/v1/jobs/\(id.rawValue)"
        h.transport.setHandler { request in
            if request.method == .delete, request.url.path == oldPath {
                return oldAnswer.response(JobScript.error(409, "the job is still running"))
            }
            if request.method == .post { return JobScript.accepted(JobScript.otherID) }
            if request.url.path.contains(JobScript.otherID.rawValue) {
                if request.url.path.hasSuffix("/transcript") { return try CallScript.transcript(JobScript.otherID) }
                if request.method == .delete { return JobScript.deleted(JobScript.otherID) }
                return CallScript.job(JobScript.otherID, "done")
            }
            return try server.handle(request)
        }
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 1)
        #expect(h.exists(folder, "transcript.json"))
        let queued = await h.deletions.pending()
        #expect(queued == [id])
        let queueText = try String(contentsOf: h.queueFile, encoding: .utf8)
        #expect(queueText.contains(id.rawValue))

        oldAnswer.allow()
        await h.settle(transcriber)
        let left = await h.deletions.pending()
        #expect(left.isEmpty)
    }

    @Test func folderRemovedDuringJobQueuesIt() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let server = JobScript.Happy()
        let counter = CallCounter()
        let location = folder.url
        h.transport.setHandler { request in
            if request.method == .get, !request.url.path.hasSuffix("/transcript"), counter.bump("poll") == 1 {
                try? FileManager.default.removeItem(at: location)
            }
            return try server.handle(request)
        }
        await h.settle(h.transcriber())
        let queued = await h.deletions.pending()
        #expect(queued == [id])
        #expect(h.notices.isEmpty)
    }

    @Test func queueIsDrainedEachPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try await h.deletions.add([other])
        h.transport.setHandler { _ in JobScript.deleted(JobScript.otherID) }
        await h.settle(h.transcriber())
        #expect(h.calls == ["DELETE /v1/jobs/\(other.rawValue)"])
        let left = await h.deletions.pending()
        #expect(left.isEmpty)
    }

    @Test func failedDeleteQueuesTheJob() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["hi"]))
        h.transport.enqueue(JobScript.error(409, "the job is still running"))
        await h.settle(h.transcriber())
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
        let queued = await h.deletions.pending()
        #expect(queued == [id])
    }

    // MARK: Staging

    @Test func stagingSweptWhenIdle() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try Data("one".utf8).write(to: h.staging.appendingPathComponent("stale-1.body"))
        try Data("two".utf8).write(to: h.staging.appendingPathComponent("stale-2.body"))
        await h.settle(h.transcriber())
        #expect(TestEnv.contents(h.staging).isEmpty)
    }

    @Test func stagingKeptWhileAJobRuns() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await gate.waitForRequest()
        let working = await transcriber.hasWork
        #expect(working)
        let body = h.staging.appendingPathComponent("in-use.body")
        try Data("body".utf8).write(to: body)
        await transcriber.runPass()
        #expect(FileManager.default.fileExists(atPath: body.path))

        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await transcriber.waitForIdle()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(!FileManager.default.fileExists(atPath: body.path))
    }

    @Test func stagingEmptyAfterUpload() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.callMeeting()
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(TestEnv.contents(h.staging).isEmpty)
        #expect(h.calls.contains("POST /v1/calls"))
    }

    // MARK: Logs

    @Test func logsCarryNoMeetingText() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        let server = JobScript.Happy()
        let detail = "Quarterly budget review \(TestEnv.tokenText)"

        // A success.
        let good = try h.inPersonMeeting(title: "Quarterly budget review")
        h.transport.setHandler { try server.handle($0) }
        await h.settle(transcriber)

        // A failure whose detail holds the title and the token.
        let bad = try h.inPersonMeeting(title: "Secret merger talks")
        h.transport.setHandler { _ in JobScript.error(422, detail) }
        await h.settle(transcriber)

        // A meeting that vanishes while its job runs.
        let gone = try h.inPersonMeeting(title: "Vanishing act")
        let goneURL = gone.url
        let counter = CallCounter()
        let again = JobScript.Happy()
        h.transport.setHandler { request in
            if request.method == .get, !request.url.path.hasSuffix("/transcript"), counter.bump("poll") == 1 {
                try? FileManager.default.removeItem(at: goneURL)
            }
            return try again.handle(request)
        }
        await h.settle(transcriber)

        let text = h.sink.entries.map(\.message).joined(separator: "\n")
        #expect(!h.sink.entries.isEmpty)
        for secret in ["Quarterly", "Secret", "Vanishing", good.name, bad.name, gone.name, detail,
                       TestEnv.tokenText, "merger"] {
            #expect(!text.contains(secret))
        }
    }

    /// Answers 409 until allowed, then whatever the test says.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var allowed = false
        init() {}
        func allow() { lock.withLock { allowed = true } }
        func response(_ blocked: HTTPResponse) -> HTTPResponse {
            lock.withLock { allowed } ? JobScript.deleted() : blocked
        }
    }
}
