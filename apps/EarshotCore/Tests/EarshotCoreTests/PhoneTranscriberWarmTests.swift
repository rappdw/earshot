import Foundation
import Testing
import EarshotCore

/// A warmer for a transcriber's closure, on its own transport.
private func makeWarmer(_ transport: any HTTPTransport, clock: any Clock) -> SummaryWarmer {
    SummaryWarmer(environment: SummaryWarmerEnvironment(
        clock: clock, logger: AppLogger(category: "summary-warm", sink: MemoryLogSink()), stampFile: nil,
        makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) }))
}

/// Answers the two warm routes the way a 1.4 earmark does, and counts requests.
private func warmingTransport() -> FakeTransport {
    let transport = FakeTransport()
    transport.setHandler { request in
        request.url.path.hasSuffix("/whoami")
            ? .json(200, #"{"label":"operator","api_version":"1.4"}"#)
            : .json(202, #"{"state":"loading"}"#)
    }
    return transport
}

struct PhoneTranscriberWarmTests {
    // MARK: Submit

    @Test func uploadStartWarmsOnce() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        _ = try await h.upload(h.transcriber())
        #expect(h.uploads.started.count == 1)
        #expect(h.warms.triggers == [.submit])
    }

    @Test func failedUploadStartDoesNotWarm() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        h.uploads.failNextStart = true
        await h.transcriber().runPass()
        #expect(h.uploads.started.isEmpty)
        #expect(h.warms.triggers.isEmpty)
    }

    @Test func awaitedUploadDoesNotWarmAgain() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        let transcriber = h.transcriber()
        _ = try await h.upload(transcriber)
        await transcriber.runPass()
        await transcriber.runPass()
        #expect(h.uploads.started.count == 1)
        #expect(h.warms.triggers == [.submit])
    }

    // MARK: Transcript

    @Test func finishedTranscriptWarms() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.scriptDone()
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.warms.triggers == [.submit, .transcript])
    }

    @Test func skippedJobDoesNotWarmForTranscript() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("skipped", error: "the audio is silent"))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.warms.triggers == [.submit])
    }

    @Test func failedJobDoesNotWarmForTranscript() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("failed", error: "the audio could not be decoded"))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.warms.triggers == [.submit])
    }

    @Test func resumedFinishDoesNotWarm() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        let folder = try h.meeting()
        let document = TranscriptDocument(title: "Weekly sync", language: "en", languages: ChannelMap(),
                                          channels: TranscriptChannels(), warnings: [],
                                          generatedAt: "2026-11-30T09:00:00+00:00", segments: [])
        try folder.writeTranscript(document)
        try h.save(.done, for: folder)
        h.transport.enqueue(JobScript.deleted())
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.calls == ["DELETE /v1/jobs/\(TestEnv.jobID.rawValue)"])
        #expect(h.warms.triggers.isEmpty)
    }

    // MARK: Nothing waits, nothing changes

    @Test func warmIsNotTranscriberWork() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        try h.meeting()
        let gate = GatedTransport()
        let warmer = makeWarmer(gate, clock: FakeClock())
        h.warmOverride = { trigger in warmer.fire(trigger) }
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        await gate.waitForRequest()   // the submit warm is held on its whoami
        h.scriptDone()
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        let hasWork = await transcriber.hasWork
        #expect(!hasWork)
        #expect(gate.requests.count == 1)   // still held; the transcriber is done without it
        gate.release(with: .json(200, #"{"api_version":"1.4"}"#))
        while gate.requests.count < 2 { await Task.yield() }
        gate.release(with: .json(202, "{}"))
        await warmer.waitForIdle()
    }

    private struct Run: Equatable {
        let statuses: [TranscriptionStatus]
        let notices: [String]
        let files: [String]
        let calls: [String]
    }

    /// One scripted job, start to finish, with the harness's warm closure as set.
    private func run(_ h: PhoneHarness) async throws -> Run {
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.job("running"))
        h.scriptDone()
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted()
        return Run(statuses: h.statuses(of: folder), notices: h.notices.map(\.identifier), files: files,
                   calls: h.calls)
    }

    @Test func statusesSameWithHangingWarm() async throws {
        let base = try PhoneHarness(); defer { base.cleanup() }
        base.warmOverride = { _ in }
        let expected = try await run(base)

        let h = try PhoneHarness(); defer { h.cleanup() }
        let gate = GatedTransport()
        let warmer = makeWarmer(gate, clock: FakeClock())
        h.warmOverride = { trigger in warmer.fire(trigger) }
        let actual = try await run(h)
        #expect(actual.statuses == expected.statuses)
        #expect(actual.notices.count == expected.notices.count)
        #expect(actual.files == expected.files)
        #expect(actual.calls == expected.calls)
        #expect(expected.statuses.last == .done)

        gate.release(with: .json(200, #"{"api_version":"1.4"}"#))
        while gate.requests.count < 2 { await Task.yield() }
        gate.release(with: .json(202, "{}"))
        await warmer.waitForIdle()
    }

    @Test(arguments: [401, 503, 500, 0])
    func statusesSameWithFailingWarm(status: Int) async throws {
        let base = try PhoneHarness(); defer { base.cleanup() }
        base.warmOverride = { _ in }
        let expected = try await run(base)

        let h = try PhoneHarness(); defer { h.cleanup() }
        let failing = FakeTransport()
        failing.setHandler { _ in
            if status == 0 { throw URLError(.notConnectedToInternet) }
            return .json(status, #"{"detail":"no"}"#)
        }
        let warmer = makeWarmer(failing, clock: FakeClock())
        h.warmOverride = { trigger in warmer.fire(trigger) }
        let actual = try await run(h)
        await warmer.waitForIdle()
        // Notice identifiers carry the upload's own id, so only their number is compared.
        #expect(actual.statuses == expected.statuses)
        #expect(actual.notices.count == expected.notices.count)
        #expect(actual.files == expected.files)
        #expect(actual.calls == expected.calls)
        #expect(!failing.requests.isEmpty)
        #expect(h.tokenRejections == 0)
    }

    @Test func noExtraNotice() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        let warmer = makeWarmer(warmingTransport(), clock: FakeClock())
        h.warmOverride = { trigger in warmer.fire(trigger) }
        let result = try await run(h)
        await warmer.waitForIdle()
        #expect(result.notices.count == 1)
    }

    @Test func warmDoesNotUseBackgroundUploads() async throws {
        let h = try PhoneHarness(); defer { h.cleanup() }
        let own = warmingTransport()
        let warmer = makeWarmer(own, clock: FakeClock())
        h.warmOverride = { trigger in warmer.fire(trigger) }
        _ = try await run(h)
        await warmer.waitForIdle()
        #expect(h.uploads.started.count == 1)
        #expect(h.uploads.started.first?.request.url.path == "/v1/transcriptions")
        #expect(!h.calls.contains { $0.contains("warm") || $0.contains("whoami") })
        #expect(own.requests.map(\.url.path) == ["/v1/whoami", "/v1/summaries/warm"])
    }
}
