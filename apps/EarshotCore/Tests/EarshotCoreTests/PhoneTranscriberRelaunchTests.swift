import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberRelaunchTests {
    private let id = TestEnv.jobID

    @Test func relaunchDuringUploadWaitsForIt() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let ticket = try await h.upload(h.transcriber())
        #expect(h.uploads.started.count == 1)

        let relaunched = h.transcriber()   // a new process: it knows only what is on disk and in the session
        await relaunched.runPass()
        #expect(h.uploads.started.count == 1)
        let waiting = await relaunched.statuses()
        #expect(waiting[folder.name] == .uploading(percent: nil))

        h.scriptDone()
        await relaunched.uploadFinished(ticket, result: h.accepted())
        await relaunched.waitForIdle()
        let state = h.savedState(folder)
        #expect(state == nil)   // finished and cleared
        #expect(try folder.readTranscript()?.segments.count == 2)
        let done = await relaunched.statuses()
        #expect(done[folder.name] == .done)
    }

    @Test func relaunchRecordsAcceptedAnswerBeforeThePoll() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let ticket = try await h.upload(h.transcriber())
        let relaunched = h.transcriber()
        h.transport.enqueue(JobScript.job("running"))
        h.clock.failNextSleep(with: CancellationError())
        await relaunched.uploadFinished(ticket, result: h.accepted())
        await relaunched.waitForIdle()
        let state = try #require(h.savedState(folder))
        #expect(state.phase == .waiting)
        #expect(state.jobID == id)
    }

    @Test func relaunchDuringPollingContinuesSameJob() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let first = h.transcriber()
        let ticket = try await h.upload(first)
        h.uploads.finish(ticket)
        h.transport.enqueue(JobScript.job("running"))
        h.clock.failNextSleep(with: CancellationError())   // the process ends during the first wait
        await first.uploadFinished(ticket, result: h.accepted())
        await first.waitForIdle()
        #expect(h.savedState(folder)?.phase == .waiting)
        let before = h.calls.count

        let second = h.transcriber()
        h.scriptDone()
        await second.runPass()
        await second.waitForIdle()
        let since = Array(h.calls.dropFirst(before))
        #expect(since == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)/transcript",
                          "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.transport.requests.allSatisfy { $0.method != .post })
        #expect(h.uploads.started.count == 1)
        #expect(try folder.readTranscript()?.segments.count == 2)
    }

    @Test func cancelledUploadIsUploadedAgain() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        let before = try #require(h.savedState(folder))
        h.uploads.finish(ticket)
        await transcriber.uploadFinished(ticket, result: .noResponse(URLError(.cancelled)))
        let waiting = await transcriber.statuses()
        #expect(waiting[folder.name] == .waitingForEarmark(.unreachable))

        await transcriber.runPass()
        #expect(h.uploads.started.count == 2)
        let again = try #require(h.uploads.started.last?.ticket)
        #expect(again.meeting == ticket.meeting)
        #expect(again.id != ticket.id)
        let after = try #require(h.savedState(folder))
        #expect(after.startedAt == before.startedAt)
        #expect(after.phase == .submitting)
    }

    @Test func staleAnswerDoesNotHideNewUpload() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let old = try await h.upload(transcriber)
        h.uploads.finish(old)
        await transcriber.uploadFinished(old, result: .noResponse(URLError(.cancelled)))
        await transcriber.runPass()
        let new = try #require(h.uploads.started.last?.ticket)
        #expect(new.id != old.id)

        await transcriber.uploadFinished(old, result: .noResponse(URLError(.cancelled)))   // delivered late
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .uploading(percent: nil))
        #expect(h.savedState(folder)?.phase == .submitting)
    }
}
