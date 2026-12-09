import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberResultTests {
    private let id = TestEnv.jobID

    /// Notes, at DELETE time, whether transcript.json already existed.
    private final class DeleteWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [Bool] = []
        func record(_ value: Bool) { lock.withLock { seen.append(value) } }
        var transcriptExisted: [Bool] { lock.withLock { seen } }
    }

    // MARK: Statuses

    @Test func progressReportsPercentOnChange() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        await transcriber.uploadProgress(ticket, sent: 10, expected: 100)
        await transcriber.uploadProgress(ticket, sent: 10, expected: 100)
        await transcriber.uploadProgress(ticket, sent: 55, expected: 100)
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .uploading(percent: 10), .uploading(percent: 55)])
    }

    @Test func statusesFollowTheJob() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.job("running"))
        h.scriptDone()
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .waiting, .transcribing, .done])
        let hasWork = await transcriber.hasWork
        #expect(!hasWork)
    }

    @Test func runningJobShowsTranscribingBeforeAnyDoneView() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("running"))
        // The wait after the running view ends the poll, so no done view is ever seen.
        h.clock.failNextSleep(with: CancellationError())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.calls.filter { $0 == "GET /v1/jobs/\(id.rawValue)" }.count == 1)
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .transcribing)
    }

    @Test func jobFailureShowsReasonAndRetryStartsOver() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let first = h.transcriber()
        let ticket = try await h.upload(first)
        h.transport.enqueue(JobScript.job("failed", error: "the audio could not be decoded"))
        h.transport.enqueue(JobScript.deleted())
        await first.uploadFinished(ticket, result: h.accepted())
        await first.waitForIdle()
        let shown = await first.statuses()
        #expect(shown[folder.name] == .failed(.jobFailed(detail: "the audio could not be decoded")))
        #expect(h.savedState(folder)?.phase == .failed)

        h.uploads.finish(ticket)
        let second = h.transcriber()
        await second.runPass()
        let again = await second.statuses()
        #expect(again[folder.name] == .failed(.jobFailed(detail: "the audio could not be decoded")))
        #expect(h.uploads.started.count == 1)

        await second.retry(folderName: folder.name)
        #expect(h.uploads.started.count == 2)
        let state = try #require(h.savedState(folder))
        #expect(state.phase == .submitting)
        #expect(state.failure == nil)
        let retried = await second.statuses()
        #expect(retried[folder.name] == .uploading(percent: nil))
    }

    @Test func refusalIsStoredAndShown() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let first = h.transcriber()
        let ticket = try await h.upload(first)
        h.uploads.finish(ticket)
        await first.uploadFinished(ticket, result: .response(JobScript.error(413, "too big")))
        let shown = await first.statuses()
        #expect(shown[folder.name] == .failed(.refused(status: 413, detail: "too big")))
        #expect(h.savedState(folder)?.phase == .failed)

        let second = h.transcriber()
        await second.runPass()
        let again = await second.statuses()
        #expect(again[folder.name] == .failed(.refused(status: 413, detail: "too big")))
        #expect(h.uploads.started.count == 1)
    }

    // MARK: Waiting for earmark

    @Test func unreachableUploadWaitsAndRetries() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.uploads.finish(ticket)
        await transcriber.uploadFinished(ticket, result: .noResponse(URLError(.notConnectedToInternet)))
        let waiting = await transcriber.statuses()
        #expect(waiting[folder.name] == .waitingForEarmark(.unreachable))
        #expect(h.savedState(folder)?.phase == .submitting)
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("far_remote.flac").path))
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("meeting.json").path))
        #expect(h.uploads.started.count == 1)

        await transcriber.runPass()
        #expect(h.uploads.started.count == 2)
        let again = await transcriber.statuses()
        #expect(again[folder.name] == .uploading(percent: nil))
    }

    @Test func serverErrorUploadWaits() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        await transcriber.uploadFinished(ticket, result: .response(JobScript.error(503, "busy")))
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .waitingForEarmark(.unreachable))
        #expect(h.savedState(folder)?.phase == .submitting)
    }

    @Test func unreachablePollingWaitsAndResumes() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber(policy: JobRunnerPolicy(maxPollRetries: 1))
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        let waiting = await transcriber.statuses()
        #expect(waiting[folder.name] == .waitingForEarmark(.unreachable))
        let state = try #require(h.savedState(folder))
        #expect(state.phase == .waiting)
        #expect(state.jobID == id)

        h.scriptDone()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        let done = await transcriber.statuses()
        #expect(done[folder.name] == .done)
        #expect(h.calls.last == "DELETE /v1/jobs/\(id.rawValue)")
        #expect(h.calls.filter { $0 == "GET /v1/jobs/\(id.rawValue)" }.count == 3)
    }

    @Test func unauthorizedUploadRoutesToToken() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        await transcriber.uploadFinished(ticket, result: .response(JobScript.error(401, "bad token")))
        #expect(h.tokenRejections == 1)
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .waitingForEarmark(.tokenRejected))
        #expect(h.savedState(folder)?.phase == .submitting)
        #expect(!h.statuses.contains { $0.status.text.contains(TestEnv.tokenText) })
        #expect(!h.sink.entries.contains { $0.message.contains(TestEnv.tokenText) })
    }

    // MARK: Success

    @Test func successWritesRoomTranscriptAndDeletes() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting(title: "Weekly sync")
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        let key = ticket.meeting
        let watch = DeleteWatch()
        let transcriptURL = folder.fileURL("transcript.json")
        let script = JobScript.Happy()
        h.transport.setHandler { request in
            if request.method == .delete {
                watch.record(FileManager.default.fileExists(atPath: transcriptURL.path))
            }
            if request.url.path.hasSuffix("/transcript") {
                return JobScript.transcript(texts: ["hello", "world"])
            }
            return try script.handle(request)
        }
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()

        let document = try #require(try folder.readTranscript())
        #expect(document.segments.map(\.text) == ["hello", "world"])
        #expect(document.segments.allSatisfy { $0.speaker == "ROOM" && $0.channel == "far" })
        #expect(document.title == "Weekly sync")
        #expect(document.generatedAt == MeetingTime.isoSeconds(h.clock.now(), timeZone: PhoneHarness.utc))
        let markdown = try String(contentsOf: folder.fileURL("transcript.md"), encoding: .utf8)
        #expect(markdown == document.markdown(folderName: folder.name))
        #expect(markdown.contains("**[00:00:00] ROOM:** hello"))
        #expect(h.calls.filter { $0.hasPrefix("DELETE") } == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(watch.transcriptExisted == [true])
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL(".earmark.json").path))
        #expect(h.notices.map(\.identifier) == ["earshot.transcript." + key])
        #expect(TranscriptReadyNotice.title == "Transcript ready")
        #expect(TranscriptReadyNotice.body == "A recording has been transcribed. Open SoundMargin to read it.")
    }

    @Test func roomEvenWhenRecordIsUnreadable() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try Data("not json".utf8).write(to: folder.fileURL("meeting.json"))
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.scriptDone(texts: ["hello"])
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        let document = try #require(try folder.readTranscript())
        #expect(document.segments.map(\.speaker) == ["ROOM"])
    }

    @Test(arguments: [("the audio is silent", "the audio is silent"), (nil, "no reason given")])
    func skippedJobWritesWarningTranscript(error: String?, shown: String) async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("skipped", error: error))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()

        let document = try #require(try folder.readTranscript())
        #expect(document.segments.isEmpty)
        #expect(document.warnings == ["far: earmark skipped the job (\(shown))"])
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL(".earmark.json").path))
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .done)
        #expect(h.notices.map(\.identifier) == ["earshot.transcript." + ticket.meeting])
    }

    @Test func noNoticeOnFailure() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        _ = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("failed", error: "boom"))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.notices.isEmpty)
    }

    @Test func killAfterTranscriptFinishesDelete() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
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
        #expect(h.calls == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.savedState(folder) == nil)
        #expect(h.notices.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .done)
        #expect(h.uploads.started.isEmpty)
    }

    @Test func writeFailureIsShownAndRetryFetchesAgain() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        // A directory in the way makes the atomic rename fail for any user, root included.
        let blocker = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocker.appendingPathComponent("inside"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        let failed = await transcriber.statuses()
        #expect(failed[folder.name] == .failed(.couldNotSave))
        #expect(h.savedState(folder)?.phase == .done)
        #expect(h.notices.isEmpty)

        try FileManager.default.removeItem(at: blocker)
        let before = h.calls.count
        h.transport.enqueue(JobScript.transcript())
        h.transport.enqueue(JobScript.deleted())
        await transcriber.retry(folderName: folder.name)
        await transcriber.waitForIdle()
        let since = Array(h.calls.dropFirst(before))
        #expect(since == ["GET /v1/jobs/\(id.rawValue)/transcript", "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.uploads.started.count == 1)
        #expect(try folder.readTranscript()?.segments.count == 1)
        let done = await transcriber.statuses()
        #expect(done[folder.name] == .done)
    }

    // MARK: Superseded and unknown answers

    @Test func supersededOrphanIsDeleted() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        try h.save(.waiting, for: folder, jobID: id)   // job A already recorded for this key
        h.transport.enqueue(JobScript.deleted(JobScript.otherID))
        h.transport.enqueue(JobScript.job(id, "running"))
        h.clock.failNextSleep(with: CancellationError())   // ends the poll that follows
        await transcriber.uploadFinished(ticket, result: h.accepted(JobScript.otherID))
        await transcriber.waitForIdle()
        #expect(h.calls.filter { $0.hasPrefix("DELETE") } == ["DELETE /v1/jobs/\(JobScript.otherID.rawValue)"])
        #expect(h.savedState(folder)?.jobID == id)
    }

    @Test func answerForUnknownMeetingDeletesJob() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let prepared = PreparedUpload(
            request: HTTPRequest(method: .post, url: URL(string: "https://earmark.example.invalid/v1/transcriptions")!),
            bodyURL: h.staging.appendingPathComponent("x.body"), contentLength: 1)
        let ticket = try #require(UploadTicket(upload: prepared, meeting: "ffffffffffffffff", slot: "far",
                                               stagingDirectory: h.staging, createdAt: h.clock.now()))
        h.transport.enqueue(JobScript.deleted())
        let transcriber = h.transcriber()
        await transcriber.uploadFinished(ticket, result: h.accepted())
        #expect(h.calls == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.savedState(folder) == nil)
        #expect(try folder.readTranscript() == nil)
    }

    // MARK: Logs

    @Test func logsCarryNoMeetingText() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let ok = try h.meeting(title: "Weekly sync", audioBytes: 4096)
        let transcriber = h.transcriber()
        let first = try await h.upload(transcriber)
        h.scriptDone()
        await transcriber.uploadFinished(first, result: h.accepted())
        await transcriber.waitForIdle()

        let detail = "Weekly sync notes \(TestEnv.tokenText)"
        let bad = try h.meeting(title: "Budget review", audioBytes: 5000)
        let second = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("failed", error: detail))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.uploadFinished(second, result: h.accepted())
        await transcriber.waitForIdle()
        let shown = await transcriber.statuses()
        #expect(shown[bad.name] == .failed(.jobFailed(detail: detail)))

        let secrets = ["Weekly sync", "Budget review", ok.name, bad.name, detail, TestEnv.tokenText]
        for entry in h.sink.entries {
            for secret in secrets { #expect(!entry.message.contains(secret)) }
        }
    }
}
