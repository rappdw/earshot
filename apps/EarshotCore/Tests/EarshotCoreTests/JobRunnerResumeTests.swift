import Foundation
import Testing
import EarshotCore

struct JobRunnerResumeTests {
    private let id = TestEnv.jobID

    private func isFinished(_ outcome: JobOutcome<EarmarkTranscript>) -> Bool {
        if case .finished = outcome { return true }
        return false
    }

    @Test func resumesWaitingWithoutUpload() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(isFinished(outcome))
        #expect(h.calls.first == "GET /v1/jobs/\(id)")
        #expect(h.uploads == 0)
    }

    @Test func resumesDoneWithoutPolling() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.done))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        #expect(isFinished(outcome))
        #expect(h.calls == ["GET /v1/jobs/\(id)/transcript"])
    }

    @Test func resumesDeletingOnlyDeletes() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.deleting))
        h.transport.enqueue(JobScript.deleted())
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .cleanedUp(.deleted))
        #expect(h.calls == ["DELETE /v1/jobs/\(id)"])
        #expect(h.store.current == nil)
        #expect(h.store.clearCount == 1)
    }

    @Test func replaysFailedWithoutRequest() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let failure = JobFailure(reason: .failed, detail: "bad audio")
        try h.store.save(h.state(.failed, failure: failure))
        let outcome = try await h.transcriptionRunner().run()
        #expect(outcome == .failed(failure, cleanup: nil))
        #expect(h.transport.requests.isEmpty)
    }

    @Test func resumesSubmittingUploadsAgain() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let started = FakeClock.defaultStart.addingTimeInterval(-500)
        try h.store.save(h.state(.submitting, startedAt: started, resubmits: 2))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        guard case .finished(_, let state) = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.uploads == 1)
        #expect(state.startedAt == started)
        #expect(state.resubmits == 2)
    }

    @Test func resumesCLIWrittenEntry() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let options = TranscriptionOptions(initialPrompt: "Kong Kafka", language: "en")
        let file = MeetingJobStateFile(folder: h.dir, slot: .transcription(channel: "far"))
        let entry: [String: Any] = ["job_id": id.rawValue, "key": h.transcriptionKey(options),
                                    "submitted_at": "2026-11-28T10:00:00+01:00"]
        try JSONSerialization.data(withJSONObject: ["jobs": ["far": entry]]).write(to: file.fileURL)
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner(options: options, store: file).run()
        #expect(isFinished(outcome))
        #expect(h.uploads == 0)
        #expect(h.calls.first == "GET /v1/jobs/\(id)")
    }

    @Test(arguments: 0...5)
    func killedAtEveryRequest(k: Int) async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let server = JobScript.Happy(killAtRequest: k)
        h.transport.setHandler { try server.handle($0) }
        let runner = h.transcriptionRunner()
        let first = await TestEnv.thrown {
            let outcome = try await runner.run()
            guard case .finished(_, let state) = outcome else { return }
            _ = try await runner.finish(state)
        }
        #expect(first is CancellationError)
        let before = h.transport.requests.count
        let second = try await h.transcriptionRunner().run()
        if k == 5 {
            #expect(second == .cleanedUp(.deleted))
        } else {
            guard case .finished(_, let state) = second else { Issue.record("\(second)"); return }
            let report = try await h.transcriptionRunner().finish(state)
            #expect(report == .deleted)
        }
        #expect(h.uploads == (k == 0 ? 2 : 1))
        let after = h.transport.requests.dropFirst(before)
        if k > 0 {
            #expect(after.allSatisfy { $0.method == .post ? false : $0.url.path.contains(id.rawValue) })
        }
        #expect(h.store.current == nil)
    }

    /// Saves in the happy path: 1 submitting, 2 waiting, 3 done, 4 deleting.
    @Test(arguments: 1...4)
    func killedAtEverySave(n: Int) async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        h.useHappyServer()
        h.store.failSave(atCall: n)
        let runner = h.transcriptionRunner()
        let first = await TestEnv.thrown {
            let outcome = try await runner.run()
            guard case .finished(_, let state) = outcome else { return }
            _ = try await runner.finish(state)
        }
        #expect(first is FakeJobStateStore.Killed)
        let second = try await h.transcriptionRunner().run()
        switch second {
        case .finished(_, let state): _ = try await h.transcriptionRunner().finish(state)
        case .cleanedUp(let report): #expect(report == .deleted)
        default: Issue.record("\(second)")
        }
        #expect(h.uploads == (n == 2 ? 2 : 1))
        #expect(h.store.current == nil)
    }

    @Test func summaryResumesWithoutResubmitting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.summaryState(.waiting))
        h.transport.enqueue(JobScript.job("done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(text: "notes"))
        let outcome = try await h.summaryRunner().run()
        guard case .finished(let s, _) = outcome else { Issue.record("\(outcome)"); return }
        #expect(s.text == "notes")
        #expect(h.uploads == 0)
        #expect(h.calls.last == "GET /v1/jobs/\(id)/summary")
    }

    // MARK: changed inputs

    private func startsFresh(old: JobState, h: RunnerHarness, runner: () -> JobRunner<TranscriptionJob>,
                             newKey: String) async throws {
        try h.store.save(old)
        h.transport.enqueue(JobScript.deleted())
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done"))
        h.transport.enqueue(JobScript.transcript(JobScript.otherID))
        let outcome = try await runner().run()
        #expect(isFinished(outcome))
        #expect(h.calls.first == "DELETE /v1/jobs/\(id)")
        #expect(h.uploads == 1)
        #expect(h.store.saves.dropFirst().first?.key == newKey)  // saves[0] is the seeded old state
        #expect(h.store.saves.dropFirst().first?.phase == .submitting)
        #expect(h.store.saves.dropFirst().first?.resubmits == 0)
        #expect(h.store.current?.jobID == JobScript.otherID)
    }

    @Test func changedGlossaryStartsFresh() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let new = TranscriptionOptions(initialPrompt: "new words")
        try await startsFresh(old: h.state(.waiting, options: TranscriptionOptions(initialPrompt: "old words"), resubmits: 2),
                              h: h, runner: { h.transcriptionRunner(options: new) }, newKey: h.transcriptionKey(new))
    }

    @Test func changedLanguageStartsFresh() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let new = TranscriptionOptions(language: "pt")
        try await startsFresh(old: h.state(.waiting, options: TranscriptionOptions(language: "en")),
                              h: h, runner: { h.transcriptionRunner(options: new) }, newKey: h.transcriptionKey(new))
    }

    @Test func replacedAudioStartsFresh() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let old = h.state(.waiting)
        try FileManager.default.setAttributes(
            [.modificationDate: RunnerHarness.audioModified.addingTimeInterval(1)], ofItemAtPath: h.audio.path)
        try await startsFresh(old: old, h: h, runner: { h.transcriptionRunner() }, newKey: h.transcriptionKey())
        #expect(old.key != h.transcriptionKey())
    }

    @Test func changedTranscriptStartsFresh() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.summaryState(.waiting))
        h.transport.enqueue(JobScript.deleted())
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(JobScript.otherID, text: "n"))
        let outcome = try await h.summaryRunner(transcript: "[00:00:02] YOU: other\n").run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.calls.first == "DELETE /v1/jobs/\(id)")
        #expect(h.uploads == 1)
    }

    @Test func changedInstructionsStartsFresh() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.summaryState(.waiting))
        h.transport.enqueue(JobScript.deleted())
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(JobScript.otherID, text: "n"))
        let outcome = try await h.summaryRunner(instructions: "Be brief.").run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.calls.first == "DELETE /v1/jobs/\(id)")
        #expect(h.uploads == 1)
    }

    @Test func sameInputsResume() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.waiting, options: TranscriptionOptions(initialPrompt: "Kong", language: "en")))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner(
            options: TranscriptionOptions(initialPrompt: "  Kong  ", language: "EN")).run()
        #expect(isFinished(outcome))
        #expect(h.uploads == 0)
        #expect(h.calls(.delete).isEmpty)
    }

    @Test func startOverIgnoresSavedState() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(JobScript.deleted())
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done"))
        h.transport.enqueue(JobScript.transcript(JobScript.otherID))
        let outcome = try await h.transcriptionRunner().run(startOver: true)
        #expect(isFinished(outcome))
        #expect(h.calls.first == "DELETE /v1/jobs/\(id)")
        #expect(h.uploads == 1)
    }

    @Test func startOverAfterFailureUploadsAgain() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.failed, failure: JobFailure(reason: .failed, detail: "x")))
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run(startOver: true)
        #expect(isFinished(outcome))
        #expect(h.calls(.delete).isEmpty)
        #expect(h.uploads == 1)
    }

    @Test(arguments: [true, false])
    func supersededDeleteFailureDoesNotStop(conflict: Bool) async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.waiting))
        if conflict { h.transport.enqueue(JobScript.error(409, "still running")) }
        else { h.transport.enqueue(failure: URLError(.notConnectedToInternet)) }
        h.transport.enqueue(JobScript.accepted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(JobScript.otherID, "done"))
        h.transport.enqueue(JobScript.transcript(JobScript.otherID))
        let outcome = try await h.transcriptionRunner().run(startOver: true)
        #expect(isFinished(outcome))
        #expect(h.uploads == 1)
    }

    @Test func freshStateSavedBeforeUpload() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let seen = StateBox()
        h.transport.setHandler { request in
            if request.method == .post {
                seen.set(h.store.current)
                return JobScript.accepted()
            }
            if request.url.path.hasSuffix("/transcript") { return JobScript.transcript() }
            return JobScript.job("done")
        }
        _ = try await h.transcriptionRunner().run()
        #expect(h.store.saves.first?.phase == .submitting)
        #expect(seen.value?.phase == .submitting)
        #expect(seen.value?.startedAt == FakeClock.defaultStart)
    }
}
