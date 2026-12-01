import Foundation
import Testing
import EarshotCore

struct JobRunnerUploadTests {
    private let id = TestEnv.jobID

    private struct Echo: Error, LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    private func prepared(_ h: RunnerHarness, startOver: Bool = false) async throws -> (PreparedUpload, JobState) {
        let preparation = try await h.transcriptionRunner().prepareUpload(startOver: startOver)
        guard case .upload(let upload, let state) = preparation else {
            Issue.record("\(preparation)")
            throw CancellationError()
        }
        return (upload, state)
    }

    // MARK: prepare

    @Test func prepareSavesSubmittingAndStagesBody() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let (upload, state) = try await prepared(h)
        #expect(h.transport.requests.isEmpty)
        #expect(state.phase == .submitting)
        #expect(h.store.current == state)
        #expect(FileManager.default.fileExists(atPath: upload.bodyURL.path))
        #expect(upload.request.method == .post)
        #expect(upload.request.url.path == "/v1/transcriptions")
        #expect(upload.request.body == .file(upload.bodyURL))
        #expect(upload.request.headers["Authorization"] != nil)
        #expect(upload.request.headers["Content-Length"] == String(upload.contentLength))
        let size = (try FileManager.default.attributesOfItem(atPath: upload.bodyURL.path)[.size] as? NSNumber)?.int64Value
        #expect(size == upload.contentLength)
    }

    @Test func prepareKeepsSubmittingState() async throws {
        let h = try RunnerHarness()
        defer { h.cleanup() }
        let old = h.state(.submitting, startedAt: Date(timeIntervalSince1970: 1_795_000_000), resubmits: 2)
        try h.store.save(old)
        let saves = h.store.saves.count
        let (_, state) = try await prepared(h)
        #expect(state == old)
        #expect(h.store.saves.count == saves)
        #expect(h.transport.requests.isEmpty)
    }

    @Test func prepareSkipsWhenJobExists() async throws {
        for phase in [JobPhase.waiting, .done, .deleting] {
            let h = try RunnerHarness(); defer { h.cleanup() }
            let saved = h.state(phase)
            try h.store.save(saved)
            let preparation = try await h.transcriptionRunner().prepareUpload()
            #expect(preparation == .noUploadNeeded(saved))
            #expect(h.transport.requests.isEmpty)
            #expect(TestEnv.contents(h.staging).isEmpty)
        }
    }

    @Test func prepareReturnsStoredFailure() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let failure = JobFailure(reason: .refused, detail: "too big", status: 413)
        let saved = h.state(.failed, failure: failure)
        try h.store.save(saved)
        let preparation = try await h.transcriptionRunner().prepareUpload()
        #expect(preparation == .noUploadNeeded(saved))
        #expect(h.store.current == saved)
    }

    @Test func prepareRestartsFailedWithoutFailure() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        // The fake store holds what it is given, so a failed state with no failure can be seeded.
        try h.store.save(h.state(.failed))
        let (_, state) = try await prepared(h)
        #expect(state.phase == .submitting)
        #expect(state.startedAt == FakeClock.defaultStart)
        #expect(h.store.current == state)
    }

    @Test func prepareDeletesJobOfOtherKey() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(JobState(key: "some-other-key", phase: .waiting, jobID: JobScript.otherID,
                                  startedAt: FakeClock.defaultStart))
        h.transport.enqueue(JobScript.deleted(JobScript.otherID))
        let (_, state) = try await prepared(h)
        #expect(h.calls == ["DELETE /v1/jobs/\(JobScript.otherID)"])
        #expect(state.phase == .submitting)
        #expect(state.key == h.transcriptionKey())
        #expect(h.store.current == state)
    }

    @Test func prepareStartOverDeletesTheSavedJob() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(h.state(.waiting))
        h.transport.enqueue(JobScript.deleted())
        let (_, state) = try await prepared(h, startOver: true)
        #expect(h.calls == ["DELETE /v1/jobs/\(id)"])
        #expect(state.phase == .submitting)
    }

    // MARK: record

    @Test func recordAcceptedMovesToWaiting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let (_, submitting) = try await prepared(h)
        let record = try h.transcriptionRunner().recordUpload(.response(JobScript.accepted()))
        guard case .accepted(let state) = record else { Issue.record("\(record)"); return }
        #expect(state.phase == .waiting)
        #expect(state.jobID == id)
        #expect(state.submittedAt == FakeClock.defaultStart)
        #expect(state.startedAt == submitting.startedAt)
        #expect(h.store.current == state)

        // run() now polls and never uploads again.
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        let outcome = try await h.transcriptionRunner().run()
        guard case .finished = outcome else { Issue.record("\(outcome)"); return }
        #expect(h.uploads == 0)
        #expect(h.calls == ["GET /v1/jobs/\(id)", "GET /v1/jobs/\(id)/transcript"])
    }

    @Test func recordRefusalSavesFailure() async throws {
        for status in [413, 415, 422] {
            let h = try RunnerHarness(); defer { h.cleanup() }
            _ = try await prepared(h)
            let record = try h.transcriptionRunner().recordUpload(.response(JobScript.error(status, "no thanks")))
            let failure = JobFailure(reason: .refused, detail: "no thanks", status: status)
            #expect(record == .refused(failure))
            #expect(h.store.current?.phase == .failed)
            #expect(h.store.current?.failure == failure)
            #expect(h.store.current?.jobID == nil)
        }
    }

    @Test func recordTransientLeavesSubmitting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let (_, submitting) = try await prepared(h)
        let record = try h.transcriptionRunner().recordUpload(.response(JobScript.error(503, "busy")))
        guard case .notAccepted(let error) = record else { Issue.record("\(record)"); return }
        #expect(error.status == 503)
        #expect(h.store.current == submitting)
    }

    @Test func recordUnauthorizedIsNotAccepted() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let (_, submitting) = try await prepared(h)
        let record = try h.transcriptionRunner().recordUpload(.response(JobScript.error(401, "bad token")))
        guard case .notAccepted(let error) = record else { Issue.record("\(record)"); return }
        #expect(error.reason == .unauthorized)
        #expect(h.store.current == submitting)
    }

    @Test func recordNoResponseLeavesSubmitting() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let (_, submitting) = try await prepared(h)
        let record = try h.transcriptionRunner().recordUpload(.noResponse(URLError(.networkConnectionLost)))
        guard case .notAccepted(let error) = record else { Issue.record("\(record)"); return }
        #expect(error.reason == .noResponse)
        #expect(h.store.current == submitting)
    }

    @Test func recordUnreadableBodyIsNotAccepted() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        let (_, submitting) = try await prepared(h)
        let record = try h.transcriptionRunner().recordUpload(
            .response(HTTPResponse(status: 202, headers: ["Content-Type": "text/html"],
                                   body: Data("<html>gateway</html>".utf8))))
        guard case .notAccepted(let error) = record else { Issue.record("\(record)"); return }
        #expect(error.reason == .unexpectedResponse)
        #expect(h.store.current == submitting)
    }

    @Test func recordSupersededReportsOrphan() throws {
        // Saved state is waiting with another job: the accepted one is an orphan.
        let waiting = try RunnerHarness(); defer { waiting.cleanup() }
        try waiting.store.save(waiting.state(.waiting, jobID: JobScript.otherID))
        let other = try waiting.transcriptionRunner().recordUpload(.response(JobScript.accepted()))
        #expect(other == .superseded(orphan: id))
        #expect(waiting.store.current?.jobID == JobScript.otherID)

        // Saved state already holds this job: nothing to delete.
        let same = try RunnerHarness(); defer { same.cleanup() }
        try same.store.save(same.state(.waiting))
        let held = try same.transcriptionRunner().recordUpload(.response(JobScript.accepted()))
        #expect(held == .superseded(orphan: nil))

        // No saved state: the accepted job is an orphan.
        let none = try RunnerHarness(); defer { none.cleanup() }
        let gone = try none.transcriptionRunner().recordUpload(.response(JobScript.accepted()))
        #expect(gone == .superseded(orphan: id))
        #expect(none.store.current == nil)

        // A refusal for a superseded upload saves nothing and names no orphan.
        let refused = try RunnerHarness(); defer { refused.cleanup() }
        let none2 = try refused.transcriptionRunner().recordUpload(.response(JobScript.error(413, "big")))
        #expect(none2 == .superseded(orphan: nil))
        #expect(refused.store.saves.isEmpty)
    }

    @Test func recordSupersededByAnotherKey() throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        try h.store.save(JobState(key: "another", phase: .submitting, startedAt: FakeClock.defaultStart))
        let record = try h.transcriptionRunner().recordUpload(.response(JobScript.accepted()))
        #expect(record == .superseded(orphan: id))
        #expect(h.store.current?.key == "another")
    }

    @Test func recordMakesNoNetworkCall() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        _ = try await prepared(h)
        _ = try h.transcriptionRunner().recordUpload(.response(JobScript.accepted()))
        #expect(h.transport.requests.isEmpty)
    }

    @Test func recordRedactsToken() async throws {
        let h = try RunnerHarness(); defer { h.cleanup() }
        _ = try await prepared(h)
        let secret = TestEnv.tokenText
        let unauthorized = try h.transcriptionRunner().recordUpload(
            .response(JobScript.error(401, "bad token \(secret) given")))
        guard case .notAccepted(let first) = unauthorized else { Issue.record("\(unauthorized)"); return }
        #expect(!first.detail.contains(secret))
        #expect(first.detail.contains(EarmarkError.redactedMarker))

        let silent = try h.transcriptionRunner().recordUpload(.noResponse(Echo(text: "failed for \(secret)")))
        guard case .notAccepted(let second) = silent else { Issue.record("\(silent)"); return }
        #expect(!second.detail.contains(secret))
        #expect(second.detail.contains(EarmarkError.redactedMarker))
    }
}
