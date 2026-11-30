import Foundation
import Testing
import EarshotCore

struct JobRunnerProgressTests {
    private let id = TestEnv.jobID

    @Test func happyPathEvents() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.job("running"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner().run(progress: log.callback)
        #expect(log.phases == [.submitting, .waiting, .waiting, .waiting, .waiting, .done])
        #expect(log.events.map(\.status) == [nil, .queued, .queued, .running, .done, .done])
        #expect(log.events.map(\.elapsed) == [0, 0, 0, 10, 20, 20])
        #expect(log.events.map(\.jobID) == [nil, id, id, id, id, id])
    }

    @Test func elapsedCountsFromSavedStart() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        try h.store.save(h.state(.waiting, startedAt: FakeClock.defaultStart.addingTimeInterval(-100)))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner().run(progress: log.callback)
        #expect(log.events.first?.elapsed == 100)
    }

    @Test func elapsedFromCLISubmittedAt() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        try h.store.save(JobState(key: h.transcriptionKey(), phase: .waiting, jobID: id,
                                  startedAt: nil, submittedAt: FakeClock.defaultStart.addingTimeInterval(-50)))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner().run(progress: log.callback)
        #expect(log.events.first?.elapsed == 50)
    }

    @Test func stageIsReported() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(JobScript.job("running", stage: "transcribe"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner().run(progress: log.callback)
        #expect(log.events.first?.stage == "transcribe")
        #expect(log.events.first?.status == .running)
    }

    @Test func retryEventsCarryTheError() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        _ = try await h.transcriptionRunner().run(progress: log.callback)
        let events = log.events
        #expect(events[0].retries == 1)
        #expect(events[0].retrying?.status == 503)
        #expect(events[1].retries == 0)
        #expect(events[1].retrying == nil)
    }

    @Test func resubmitsReported() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(JobScript.error(404, "no such job"))
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done"))
        h.transport.enqueue(JobScript.transcript(JobScript.otherID))
        _ = try await h.transcriptionRunner().run(progress: log.callback)
        #expect(log.events.first?.phase == .submitting)
        #expect(log.events.first?.resubmits == 1)
        #expect(log.events.last?.resubmits == 1)
    }

    @Test func finishReportsDeleting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        h.transport.enqueue(JobScript.deleted())
        _ = try await h.transcriptionRunner().finish(h.state(.done), progress: log.callback)
        #expect(log.phases == [.deleting])
        #expect(log.events.first?.jobID == id)
    }

    @Test func cancelDuringPollWaitLeavesWaiting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("queued"))
        h.clock.failNextSleep(with: CancellationError())
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
        #expect(error is CancellationError)
        #expect(h.store.current?.phase == .waiting)
        #expect(h.store.current?.jobID == id)
        #expect(h.calls(.delete).isEmpty)
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.uploads == 1)
    }

    @Test func cancelledTaskSendsNothing() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let runner = h.transcriptionRunner()
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await runner.run()
        }
        task.cancel()
        let error = await TestEnv.thrown { try await task.value }
        #expect(error is CancellationError)
        #expect(h.transport.requests.isEmpty)
        #expect(h.store.saves.isEmpty)
    }

    @Test func cancellationIsNotRetried() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let log = ProgressLog()
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(failure: CancellationError())
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run(progress: log.callback) }
        #expect(error is CancellationError)
        #expect(h.clock.sleeps.isEmpty)
        #expect(log.events.allSatisfy { $0.retries == 0 })
        #expect(h.transport.requests.count == 1)
        #expect(h.store.current?.phase == .waiting)
    }

    @Test func cancelDuringUploadLeavesSubmitting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        h.transport.enqueue(failure: CancellationError())
        let error = await TestEnv.thrown { try await h.transcriptionRunner().run() }
        #expect(error is CancellationError)
        #expect(h.store.current?.phase == .submitting)
        #expect(h.store.current?.jobID == nil)
    }
}
