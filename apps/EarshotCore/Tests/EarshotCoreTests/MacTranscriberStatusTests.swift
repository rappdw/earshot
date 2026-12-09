import Foundation
import Testing
import EarshotCore

struct MacTranscriberStatusTests {
    private let id = TestEnv.jobID

    private final class Snapshots: @unchecked Sendable {
        private let lock = NSLock()
        private var states: [JobState?] = []
        func add(_ state: JobState?) { lock.withLock { states.append(state) } }
        var all: [JobState?] { lock.withLock { states } }
    }

    // MARK: Progress

    @Test func submittingShowsUploading() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).first == .uploading(percent: nil))
    }

    @Test func uploadShowsBeforeTheJobReportsAnything() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        // The state file cannot be written, so the job ends before its first report.
        try FileManager.default.createDirectory(at: folder.fileURL(".earmark.json"), withIntermediateDirectories: true)
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .failed(.couldNotSave)])
        #expect(h.transport.requests.isEmpty)
    }

    @Test func queuedShowsWaiting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id, status: "queued"))
        h.transport.enqueue(JobScript.job("failed", error: "nope"))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let log = h.statuses(of: folder)
        #expect(log.contains(.waiting))
        #expect(!log.contains(.transcribing))
    }

    @Test func runningShowsTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id, status: "queued"))
        h.transport.enqueue(JobScript.job("running"))
        h.transport.enqueue(JobScript.job("failed", error: "nope"))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let log = h.statuses(of: folder)
        let waiting = try #require(log.firstIndex(of: .waiting))
        let transcribing = try #require(log.firstIndex(of: .transcribing))
        #expect(waiting < transcribing)
    }

    @Test func fetchShowsTranscribing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .done)
        h.transport.setHandler { _ in JobScript.error(503, "busy") }
        await h.settle(h.transcriber(policy: JobRunnerPolicy(maxPollRetries: 1)))
        #expect(h.statuses(of: folder) == [.transcribing, .waitingForEarmark(.unreachable)])
    }

    @Test func successShowsDone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id, status: "queued"))
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.job("running"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["hi"]))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .waiting, .transcribing, .done])
    }

    @Test func resubmitShowsUploadingAgain() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.error(404, "unknown job"))
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        let log = h.statuses(of: folder)
        #expect(log.filter { $0 == .uploading(percent: nil) }.count == 2)
        #expect(log.last == .done)
    }

    @Test func retryingReportChangesNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.transport.enqueue(JobScript.job("queued"))
        h.transport.enqueue(JobScript.job("failed", error: "bad"))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .waiting, .failed(.jobFailed(detail: "bad"))])
    }

    @Test func retryingReportBeforeAnyStatusShowsNothing() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        h.transport.enqueue(JobScript.error(503, "busy"))
        h.transport.enqueue(JobScript.job("running"))
        h.transport.enqueue(JobScript.job("failed", error: "bad"))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        // A failed job view maps to Waiting for the instant before the failure shows.
        #expect(h.statuses(of: folder) == [.transcribing, .waiting, .failed(.jobFailed(detail: "bad"))])
    }

    // MARK: Failures

    @Test func jobFailedShowsReasonVerbatim() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let detail = "<b>x</b> [a](https://e.invalid)"
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("failed", error: detail))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let status = try #require(h.statuses(of: folder).last)
        #expect(status.text(for: .mac) == "Failed: earmark could not transcribe it (<b>x</b> [a](https://e.invalid)).")
        #expect(status.canRetry)
        #expect(h.farState(folder)?.phase == .failed)
        let sent = h.calls.count

        let second = h.transcriber()
        await h.settle(second)
        let shown = await second.items()
        #expect(shown.first?.status == status)
        #expect(h.calls.count == sent)
    }

    @Test func refusedShowsHTTPAndDetail() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.error(422, "bad form"))
        await h.settle(h.transcriber())
        let status = try #require(h.statuses(of: folder).last)
        #expect(status == .failed(.refused(status: 422, detail: "bad form")))
        #expect(status.text(for: .mac) == "Failed: earmark refused the recording (HTTP 422): bad form")
        #expect(h.farState(folder)?.phase == .failed)
    }

    @Test func lostShowsLost() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        let post = JobScript.accepted(id)
        h.transport.setHandler { request in
            request.method == .post ? post : JobScript.error(404, "unknown job")
        }
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .failed(.lost))
        #expect(h.calls.filter { $0 == "POST /v1/transcriptions" }.count == 4)
    }

    @Test func unreachableShowsMacWaitingText() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        await h.settle(h.transcriber())
        let status = try #require(h.statuses(of: folder).last)
        #expect(status == .waitingForEarmark(.unreachable))
        #expect(status.text(for: .mac) == "Waiting for earmark. SoundMargin tries again every few minutes.")
        #expect(h.farState(folder)?.phase == .submitting)
    }

    @Test func tokenRejectedShowsWaiting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.error(401, "bad token"))
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .waitingForEarmark(.tokenRejected))
    }

    // MARK: Retry

    @Test func retryStartsAFailedJobOver() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("failed", error: "bad"))
        h.transport.enqueue(JobScript.deleted())
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.farState(folder)?.phase == .failed)
        #expect(h.calls.filter { $0 == "POST /v1/transcriptions" }.count == 1)

        let snapshots = Snapshots()
        let location = folder
        let second = JobScript.accepted(JobScript.otherID)
        h.transport.setHandler { request in
            if request.method == .post {
                snapshots.add(try? MeetingJobStateFile(folder: location.url, slot: .transcription(channel: "far")).load())
                return second
            }
            if request.url.path.hasSuffix("/transcript") { return JobScript.transcript(JobScript.otherID) }
            if request.method == .delete { return JobScript.deleted(JobScript.otherID) }
            return JobScript.job(JobScript.otherID, "done")
        }
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.calls.filter { $0 == "POST /v1/transcriptions" }.count == 2)
        let first: JobState?? = snapshots.all.first
        let flat: JobState? = first ?? nil
        let atPost = try #require(flat)
        #expect(atPost.phase == .submitting)
        #expect(atPost.failure == nil)
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func failedStaysFailedWithoutRetry() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.error(422, "bad form"))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        await h.settle(transcriber)
        #expect(h.calls.filter { $0.hasPrefix("POST") }.count == 1)
        #expect(h.statuses(of: folder).last == .failed(.refused(status: 422, detail: "bad form")))
    }

    @Test func retryClearsHeldFailure() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        // transcript.md is a folder, so the write fails after the job is done.
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["first"]))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(h.farState(folder)?.phase == .done)
        #expect(!h.exists(folder, "transcript.json"))
        #expect(h.notices.isEmpty)

        let sent = h.calls.count
        await h.settle(transcriber)
        #expect(h.calls.count == sent)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))

        try FileManager.default.removeItem(at: folder.fileURL("transcript.md"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["again"]))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.notices.count == 1)
    }

    @Test func failedJSONWriteLeavesUserMarkdownAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        // transcript.json is a folder, so our json write fails; transcript.md is not ours.
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.json"), withIntermediateDirectories: true)
        try Data("user text".utf8).write(to: folder.fileURL("transcript.md"))
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(try Data(contentsOf: folder.fileURL("transcript.md")) == Data("user text".utf8))
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("transcript.json").path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
    }

    @Test func failedMarkdownWriteRemovesOnlyOurJSONAndRetries() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try FileManager.default.createDirectory(at: folder.fileURL("transcript.md"), withIntermediateDirectories: true)
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["first"]))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .failed(.couldNotSave))
        #expect(!h.exists(folder, "transcript.json"))
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("transcript.md").path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)

        // The next pass does not read a json-only folder as finished, and Retry fetches again.
        try FileManager.default.removeItem(at: folder.fileURL("transcript.md"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["again"]))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.retry(id: h.id(folder))
        await transcriber.waitForIdle()
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.exists(folder, "transcript.md"))
    }

    @Test func transcriptPairFromTheCLIIsNeverRemoved() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        // The CLI's markdown appears when the transcript is fetched, and the json path is blocked.
        let md = folder.fileURL("transcript.md")
        let json = folder.fileURL("transcript.json")
        let server = JobScript.Happy()
        h.transport.setHandler { request in
            if request.url.path.hasSuffix("/transcript") {
                try FileManager.default.createDirectory(at: json, withIntermediateDirectories: true)
                try Data("cli md".utf8).write(to: md)
            }
            return try server.handle(request)
        }
        await h.settle(h.transcriber())
        #expect(try Data(contentsOf: md) == Data("cli md".utf8))
        #expect(FileManager.default.fileExists(atPath: json.path))
    }

    // MARK: Retry pass

    @Test func unreachableWantsRetryPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let wants = await transcriber.wantsRetryPass
        #expect(wants)

        // The same pass again, with earmark back: it sends the job.
        h.transport.enqueue(JobScript.accepted(id))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["ok"]))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(transcriber)
        let after = await transcriber.wantsRetryPass
        #expect(!after)
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func waitEndsWhenTheNextPassFails() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.inPersonMeeting()
        h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let waiting = await transcriber.wantsRetryPass
        #expect(waiting)

        h.transport.enqueue(JobScript.error(422, "bad form"))
        await h.settle(transcriber)
        let after = await transcriber.wantsRetryPass
        #expect(!after)
    }

    @Test func failureWantsNoRetryPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.error(422, "bad form"))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let wants = await transcriber.wantsRetryPass
        #expect(!wants)
    }

    @Test func tokenRejectionWantsNoRetryPass() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.error(401, "bad token"))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let wants = await transcriber.wantsRetryPass
        #expect(!wants)
    }

    @Test func hasWorkIsFalseWhenIdle() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        _ = try h.inPersonMeeting()
        h.scriptSingleDone()
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let busy = await transcriber.hasWork
        #expect(!busy)
    }
}
