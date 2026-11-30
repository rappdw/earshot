import Foundation
import Testing
import EarshotCore

struct JobRunnerCallTests {
    private let id = TestEnv.jobID

    @Test func happyCall() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.useHappyServer()
        let runner = h.runner()
        let outcome = try await runner.run()
        guard case .finished(let transcript, let state) = outcome else { Issue.record("\(outcome)"); return }
        #expect(transcript.channels != nil)
        #expect(state.phase == .done)
        #expect(h.calls == ["GET /v1/whoami", "POST /v1/calls", "GET /v1/jobs/\(id)", "GET /v1/jobs/\(id)",
                            "GET /v1/jobs/\(id)", "GET /v1/jobs/\(id)/transcript"])
        let report = try await runner.finish(state)
        #expect(report == .deleted)
        #expect(h.calls.filter { $0.hasPrefix("DELETE") } == ["DELETE /v1/jobs/\(id)"])
        #expect(h.store.current == nil)
        #expect(h.store.clearCount == 1)
        #expect(h.stagingFiles == [])
    }

    @Test func resumeWaitingSendsNoUpload() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.waiting))
        h.useHappyServer()
        let outcome = try await h.runner().run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(!h.calls.contains("GET /v1/whoami"))
        #expect(!h.calls.contains("POST /v1/calls"))
    }

    @Test func resumeFromMeetingFolder() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        let file = MeetingJobStateFile(folder: h.dir, slot: .transcription(channel: MeetingJobStateFile.callChannel))
        let farEntry: [String: Any] = ["job_id": JobScript.otherID.rawValue, "key": "abc", "submitted_at": "2026-11-28T10:00:00+01:00"]
        try JSONSerialization.data(withJSONObject: ["jobs": ["far": farEntry]]).write(to: file.fileURL)
        h.useHappyServer(killAtRequest: 2)

        let first = await TestEnv.thrown { try await h.runner(store: file).run() }
        #expect(first is CancellationError)
        let top = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file.fileURL)) as? [String: Any])
        let jobs = try #require(top["jobs"] as? [String: Any])
        let call = try #require(jobs["call"] as? [String: Any])
        #expect(call["job_id"] as? String == id.rawValue)
        #expect(jobs["far"] != nil)

        let before = h.calls.count
        let runner = h.runner(store: file)
        let outcome = try await runner.run()
        guard case .finished(_, let state) = outcome else { Issue.record("\(outcome)"); return }
        #expect(!h.calls[before...].contains("POST /v1/calls"))
        _ = try await runner.finish(state)
        let after = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file.fileURL)) as? [String: Any])
        let left = try #require(after["jobs"] as? [String: Any])
        #expect(Array(left.keys) == ["far"])
    }

    @Test func transientSubmitRetried() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("done"))
        h.transport.enqueue(try CallScript.transcript())
        let reports = ProgressLog()
        let outcome = try await h.runner().run(progress: reports.callback)
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 2)
        #expect(h.clock.sleeps.count == 2)
        #expect(reports.events.contains { $0.retries > 0 && $0.retrying != nil })
    }

    @Test func lostJobResubmits() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.error(404, "no such job"))
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(CallScript.job(JobScript.otherID, "done"))
        h.transport.enqueue(try CallScript.transcript(JobScript.otherID))
        let outcome = try await h.runner().run()
        guard case .finished(_, let state) = outcome else { Issue.record("\(outcome)"); return }
        #expect(state.resubmits == 1)
        #expect(h.calls.filter { $0 == "GET /v1/whoami" }.count == 2)
        #expect(h.calls.filter { $0 == "POST /v1/calls" }.count == 2)
    }

    @Test func failedCallEndsAndDeletes() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("failed", error: "no speech found on any channel"))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.runner().run()
        #expect(outcome == .failed(JobFailure(reason: .failed, detail: "no speech found on any channel"),
                                   cleanup: .deleted))
        #expect(h.store.current?.phase == .failed)
        #expect(h.calls.last == "DELETE /v1/jobs/\(id)")
    }

    @Test func refusedCallFails() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.error(422, "unknown field 'x' ..."))
        let outcome = try await h.runner().run()
        #expect(outcome == .failed(JobFailure(reason: .refused, detail: "unknown field 'x' ...", status: 422),
                                   cleanup: nil))
        #expect(!h.calls.contains { $0.hasPrefix("DELETE") })
    }

    @Test func oldServerKeepsSubmitting() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        h.transport.enqueue(CallScript.whoami("1.1"))
        let error = await TestEnv.thrown { try await h.runner().run() }
        #expect(error as? CallsUnsupportedError == CallsUnsupportedError(serverVersion: EarmarkAPIVersion(major: 1, minor: 1)))
        #expect(h.calls == ["GET /v1/whoami"])
        let saved = try #require(h.store.current)
        #expect(saved.phase == .submitting)
        #expect(saved.key == h.key())
        #expect(saved.jobID == nil)
        #expect(saved.failure == nil)

        h.useHappyServer()
        let outcome = try await h.runner().run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.calls.contains("POST /v1/calls"))
    }

    @Test func changedInputsDeleteOldJob() async throws {
        let h = try CallHarness(); defer { h.cleanup() }
        try h.store.save(JobState(key: "0000000000000000", phase: .waiting, jobID: JobScript.otherID,
                                  startedAt: FakeClock.defaultStart))
        h.transport.enqueue(JobScript.deleted(JobScript.otherID))
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(CallScript.job("done"))
        h.transport.enqueue(try CallScript.transcript())
        let outcome = try await h.runner().run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(Array(h.calls.prefix(3)) == ["DELETE /v1/jobs/\(JobScript.otherID)", "GET /v1/whoami", "POST /v1/calls"])
    }
}
