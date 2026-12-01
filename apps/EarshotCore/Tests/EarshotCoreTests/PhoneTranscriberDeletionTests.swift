import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberDeletionTests {
    private let id = TestEnv.jobID

    @Test func answerForDeletedMeetingQueuesItsJob() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let queue = h.deletionQueue()
        let transcriber = h.transcriber(transport: h.transport, deletions: queue)
        let ticket = try await h.upload(transcriber)
        try FileManager.default.removeItem(at: folder.url)

        h.transport.enqueue(JobScript.error(409, "job is queued"))
        await transcriber.uploadFinished(ticket, result: h.accepted())
        #expect(h.calls == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(await queue.pending() == [id])

        h.transport.enqueue(JobScript.deleted(id))
        let report = await queue.drain(using: TestEnv.client(h.transport))
        #expect(report.deleted == 1)
        #expect(await queue.pending().isEmpty)
    }

    @Test func answerForDeletedMeetingIsDeletedAtOnceWhenEarmarkAllows() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let queue = h.deletionQueue()
        let transcriber = h.transcriber(transport: h.transport, deletions: queue)
        let ticket = try await h.upload(transcriber)
        try FileManager.default.removeItem(at: folder.url)
        h.transport.enqueue(JobScript.deleted(id))
        await transcriber.uploadFinished(ticket, result: h.accepted())
        #expect(await queue.pending().isEmpty)
    }

    @Test func supersededOrphanIsQueued() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let queue = h.deletionQueue()
        let transcriber = h.transcriber(transport: h.transport, deletions: queue)
        let ticket = try await h.upload(transcriber)
        try h.save(.waiting, for: folder, jobID: id)   // job A already recorded for this key
        h.transport.enqueue(JobScript.error(409, "job is queued"))
        h.transport.enqueue(JobScript.job(id, "running"))
        h.clock.failNextSleep(with: CancellationError())   // ends the poll that follows
        await transcriber.uploadFinished(ticket, result: h.accepted(JobScript.otherID))
        await transcriber.waitForIdle()
        #expect(h.calls.filter { $0.hasPrefix("DELETE") } == ["DELETE /v1/jobs/\(JobScript.otherID.rawValue)"])
        #expect(await queue.pending() == [JobScript.otherID])
        #expect(h.savedState(folder)?.jobID == id)
    }

    @Test func withoutAQueueTheOrphanGetsOneDelete() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber(transport: h.transport, deletions: nil)
        let ticket = try await h.upload(transcriber)
        try FileManager.default.removeItem(at: folder.url)
        h.transport.enqueue(JobScript.error(409, "job is queued"))
        await transcriber.uploadFinished(ticket, result: h.accepted())
        #expect(h.calls == ["DELETE /v1/jobs/\(id.rawValue)"])
    }
}
