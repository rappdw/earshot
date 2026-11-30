import Foundation
import Testing
import EarshotCore

struct JobRunnerFinishTests {
    private let id = TestEnv.jobID

    private func finishedState(_ h: RunnerHarness) async throws -> JobState {
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        guard case .finished(_, let state) = outcome else { throw JobRunnerError.notFinished(.failed) }
        return state
    }

    @Test func runDoesNotDelete() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        #expect(h.calls(.delete).isEmpty)
        #expect(state.phase == .done)
        #expect(h.store.current?.phase == .done)
        #expect(h.store.clearCount == 0)
    }

    @Test func finishDeletesAndClears() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        h.transport.enqueue(JobScript.deleted())
        let report = try await h.transcriptionRunner().finish(state)
        #expect(report == .deleted)
        #expect(h.calls(.delete) == ["/v1/jobs/\(id)"])
        #expect(h.store.clearCount == 1)
        #expect(h.store.current == nil)
    }

    @Test func finishSavesDeletingFirst() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        let seen = StateBox()
        h.transport.setHandler { _ in
            seen.set(h.store.current)
            return JobScript.deleted()
        }
        _ = try await h.transcriptionRunner().finish(state)
        #expect(seen.value?.phase == .deleting)
        #expect(seen.value?.jobID == id)
    }

    @Test func finishReportsFailure() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        h.transport.enqueue(JobScript.error(500, "boom"))
        let report = try await h.transcriptionRunner().finish(state)
        guard case .failed(let e) = report else { Issue.record("\(report)"); return }
        #expect(e.status == 500)
        #expect(h.store.current == nil)
        #expect(h.store.clearCount == 1)
    }

    @Test func finishRetriesTransient() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.enqueueNoResponse()
        h.transport.enqueue(JobScript.deleted())
        let report = try await h.transcriptionRunner().finish(state)
        #expect(report == .deleted)
        #expect(h.clock.sleeps == [10, 10])
    }

    @Test func finishTransientPastLimit() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        h.enqueueNoResponse(3)
        let report = try await h.transcriptionRunner().finish(state)
        guard case .failed(let e) = report else { Issue.record("\(report)"); return }
        #expect(e.reason == .noResponse)
        #expect(h.store.current == nil)
        #expect(h.calls(.delete).count == 3)
    }

    @Test(arguments: [404, 410])
    func finishGoneIsAlreadyGone(status: Int) async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        h.transport.enqueue(JobScript.error(status, "gone"))
        #expect(try await h.transcriptionRunner().finish(state) == .alreadyGone)
        #expect(h.store.current == nil)
    }

    @Test func finishOnWrongPhaseThrows() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        for state in [h.state(.waiting), h.state(.failed, failure: JobFailure(reason: .failed, detail: "x")),
                      h.state(.submitting)] {
            let error = await TestEnv.thrown { try await h.transcriptionRunner().finish(state) }
            #expect(error as? JobRunnerError == .notFinished(state.phase))
        }
        #expect(h.transport.requests.isEmpty)
        #expect(h.store.saves.isEmpty)
    }

    @Test func finishCancelledKeepsDeleting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let state = try await finishedState(h)
        h.transport.enqueue(failure: CancellationError())
        let error = await TestEnv.thrown { try await h.transcriptionRunner().finish(state) }
        #expect(error is CancellationError)
        #expect(h.store.current?.phase == .deleting)
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .cleanedUp(.deleted))
        #expect(h.store.current == nil)
    }
}
