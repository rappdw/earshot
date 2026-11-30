import Foundation
import Testing
import EarshotCore

struct JobRunnerResubmitTests {
    private func resubmitsOnce(_ lost: HTTPResponse, phase: JobPhase, summary: Bool = false) async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        try h.store.save(summary ? h.summaryState(phase) : h.state(phase))
        h.transport.enqueue(lost)
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done", kind: summary ? "summary" : "transcription"))
        if summary {
            h.transport.enqueue(JobScript.summary(JobScript.otherID, text: "notes"))
            let outcome = try await h.summaryRunner().run()
            guard case .finished(_, let state) = outcome else { Issue.record("\(outcome)"); return }
            #expect(state.resubmits == 1)
        } else {
            h.transport.enqueue(JobScript.transcript(JobScript.otherID))
            let outcome = try await h.transcriptionRunner().run()
            guard case .finished(_, let state) = outcome else { Issue.record("\(outcome)"); return }
            #expect(state.resubmits == 1)
            #expect(state.jobID == JobScript.otherID)
        }
        #expect(h.uploads == 1)
        #expect(h.calls(.delete).isEmpty)
        #expect(h.clock.sleeps.isEmpty)
    }

    @Test func job404Resubmits() async throws {
        try await resubmitsOnce(JobScript.error(404, "no such job"), phase: .waiting)
    }

    @Test func job410Resubmits() async throws {
        try await resubmitsOnce(JobScript.error(410, "gone"), phase: .waiting)
    }

    @Test func transcript404Resubmits() async throws {
        try await resubmitsOnce(JobScript.error(404, "no such job"), phase: .done)
    }

    @Test func transcript410Resubmits() async throws {
        try await resubmitsOnce(JobScript.error(410, "gone"), phase: .done)
    }

    @Test func summary410Resubmits() async throws {
        try await resubmitsOnce(JobScript.error(410, "gone"), phase: .done, summary: true)
    }

    @Test func resubmitSavesBeforeUpload() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        try h.store.save(h.state(.waiting))
        let seen = StateBox()
        h.transport.enqueue(JobScript.error(404, "no such job"))
        h.transport.setHandler { request in
            if request.method == .post {
                seen.set(h.store.current)
                return JobScript.accepted(JobScript.otherID)
            }
            if request.url.path.hasSuffix("/transcript") { return JobScript.transcript(JobScript.otherID) }
            return JobScript.job(JobScript.otherID, "done")
        }
        _ = try await h.transcriptionRunner().run()
        #expect(seen.value?.phase == .submitting)
        #expect(seen.value?.jobID == nil)
        #expect(seen.value?.resubmits == 1)
    }

    @Test func atMostThreeResubmits() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.setHandler { request in
            request.method == .post ? JobScript.accepted() : JobScript.error(404, "no such job")
        }
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .failed(JobFailure(reason: .lost, detail: "earmark no longer has the job"), cleanup: nil))
        #expect(h.uploads == 4)
        #expect(h.calls(.delete).isEmpty)
        #expect(h.store.current?.phase == .failed)
        #expect(h.store.current?.jobID == nil)
        #expect(h.store.current?.resubmits == 3)
    }

    @Test func resubmitCountSurvivesReload() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        try h.store.save(h.state(.waiting, resubmits: 3))
        h.transport.enqueue(JobScript.error(404, "no such job"))
        let outcome = try await h.transcriptionRunner().run()
        guard case .failed(let f, nil) = outcome else { Issue.record("\(outcome)"); return }
        #expect(f.reason == .lost)
        #expect(h.uploads == 0)
    }

    @Test func customResubmitLimit() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.error(404, "no such job"))
        let outcome = try await h.transcriptionRunner(policy: JobRunnerPolicy(maxResubmits: 0)).run()
        guard case .failed(let f, nil) = outcome else { Issue.record("\(outcome)"); return }
        #expect(f.reason == .lost)
        #expect(h.uploads == 1)
    }
}

final class StateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var state: JobState?
    func set(_ s: JobState?) { lock.withLock { state = s } }
    var value: JobState? { lock.withLock { state } }
}
