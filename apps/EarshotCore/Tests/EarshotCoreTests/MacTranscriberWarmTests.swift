import Foundation
import Testing
import EarshotCore

private func makeWarmer(_ transport: any HTTPTransport) -> SummaryWarmer {
    SummaryWarmer(environment: SummaryWarmerEnvironment(
        clock: FakeClock(), logger: AppLogger(category: "summary-warm", sink: MemoryLogSink()), stampFile: nil,
        makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) }))
}

struct MacTranscriberWarmTests {
    private let id = TestEnv.jobID

    private func count(_ trigger: SummaryWarmTrigger, in h: MacTranscriberHarness) -> Int {
        h.warms.triggers.filter { $0 == trigger }.count
    }

    // MARK: Submit

    @Test func callSubmitWarms() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.callMeeting()
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.warms.triggers.first == .submit)
        #expect(count(.submit, in: h) == 1)
    }

    @Test func inPersonSubmitWarms() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.inPersonMeeting()
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit, .transcript])
    }

    @Test func pendingTranscribeWarms() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        await transcriber.transcribe(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.warms.triggers == [.submit, .transcript])
    }

    @Test func transcribeAgainWarms() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        h.answerEveryCall()
        await h.settle(h.transcriber())
        #expect(h.isFromMix(folder))
        #expect(h.warms.triggers == [.submit, .transcript])
    }

    @Test func resumedPollDoesNotWarm() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.callMeeting()
        h.transport.enqueue(CallScript.whoami("1.3"))
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(failure: CancellationError())
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit])

        h.transport.enqueue(CallScript.job(id, "done"))
        h.transport.enqueue(try CallScript.transcript(id))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber())
        // The relaunched transcriber resumed the poll: no second submit, one transcript.
        #expect(h.warms.triggers == [.submit, .transcript])
    }

    @Test func resumedFinishDoesNotWarm() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit, .transcript])
        // A saved done state beside an existing transcript only finishes on earmark.
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .done)
        let before = h.calls.count
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber())
        #expect(Array(h.calls.dropFirst(before)) == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.warms.triggers == [.submit, .transcript])
    }

    @Test func deferredTranscribeAgainDoesNotWarmUntilStarted() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let first = try h.oldCall(title: "First")
        let second = try h.oldCall(title: "Second")
        try h.requestTranscribeAgain(first)
        try h.requestTranscribeAgain(second)
        let hold = HoldFirstTransport(rest: h.transport)
        h.overrideTransport = hold
        for _ in 0..<2 {
            h.transport.enqueue(JobScript.accepted(id))
            h.transport.enqueue(CallScript.job(id, "done"))
            h.transport.enqueue(try CallScript.transcript(id))
            h.transport.enqueue(JobScript.deleted(id))
            h.transport.enqueue(CallScript.whoami("1.3"))
        }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await hold.gate.waitForRequest()
        // One job runs (held on its first request); the other shows Waiting and has not been submitted.
        #expect(h.warms.triggers == [.submit])
        #expect([first, second].filter { h.statuses(of: $0).last == .waiting }.count == 1)
        hold.gate.release(with: CallScript.whoami("1.3"))
        await transcriber.waitForIdle()
        #expect(count(.submit, in: h) == 2)
        #expect(count(.transcript, in: h) == 2)
    }

    @Test func noRouteDoesNotWarm() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        // Neither channel's audio: nothing to send.
        for name in ["near_me.flac", "far_remote.flac"] {
            try FileManager.default.removeItem(at: folder.fileURL(name))
        }
        await h.settle(h.transcriber())
        #expect(h.warms.triggers.isEmpty)
        #expect(h.calls.isEmpty)
    }

    // MARK: Transcript

    @Test func finishedTranscriptWarms() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit, .transcript])
        #expect(try folder.readTranscript() != nil)
    }

    @Test func transcribeAgainResultWarms() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        #expect(h.notices.isEmpty)   // a Transcribe Again result posts no notice, and still warms
        #expect(h.warms.triggers.last == .transcript)
    }

    @Test func skippedChannelDoesNotWarmForTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "skipped", error: "the audio is silent"))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit])
    }

    @Test func failedJobDoesNotWarmForTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job(id, "failed", error: "the audio could not be decoded"))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit])
    }

    @Test func transcriptWrittenMeanwhileDoesNotWarm() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let json = folder.fileURL("transcript.json"), md = folder.fileURL("transcript.md")
        h.writeHook = { step in
            if step == .beforeJSON {
                try? Data("cli json".utf8).write(to: json)
                try? Data("cli md".utf8).write(to: md)
            }
        }
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.warms.triggers == [.submit])
    }

    // MARK: Nothing waits, nothing changes

    private func runJob(_ h: MacTranscriberHarness) async throws -> [TranscriptionStatus] {
        let folder = try h.callMeeting()
        try h.scriptCallDone()
        await h.settle(h.transcriber())
        return h.statuses(of: folder)
    }

    @Test func itemsSameWithHangingWarm() async throws {
        let base = try MacTranscriberHarness(); defer { base.cleanup() }
        base.warmOverride = { _ in }
        let expected = try await runJob(base)

        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let gate = GatedTransport()
        let warmer = makeWarmer(gate)
        h.warmOverride = { trigger in warmer.fire(trigger) }
        let actual = try await runJob(h)
        #expect(actual == expected)
        #expect(expected.last == .done)
        #expect(h.calls == base.calls)
        gate.release(with: .json(200, #"{"api_version":"1.4"}"#))
        while gate.requests.count < 2 { await Task.yield() }
        gate.release(with: .json(202, "{}"))
        await warmer.waitForIdle()
    }

    @Test(arguments: [401, 503, 0])
    func itemsSameWithFailingWarm(status: Int) async throws {
        let base = try MacTranscriberHarness(); defer { base.cleanup() }
        base.warmOverride = { _ in }
        let expected = try await runJob(base)

        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let failing = FakeTransport()
        failing.setHandler { _ in
            if status == 0 { throw URLError(.notConnectedToInternet) }
            return .json(status, #"{"detail":"no"}"#)
        }
        let warmer = makeWarmer(failing)
        h.warmOverride = { trigger in warmer.fire(trigger) }
        let actual = try await runJob(h)
        await warmer.waitForIdle()
        #expect(actual == expected)
        #expect(!failing.requests.isEmpty)
        #expect(h.calls == base.calls)
    }
}
