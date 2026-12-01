import Foundation
import Testing
import EarshotCore

/// Each progress mapping is checked where nothing else could have set the same
/// status first: a fresh transcriber over a saved job state, so the accepted
/// answer's `.waiting` and an earlier `.transcribing` cannot mask it.
struct PhoneTranscriberProgressTests {
    private let id = TestEnv.jobID

    /// A fresh transcriber's pass over a meeting with a saved job in `phase`.
    private func resume(_ h: PhoneHarness, phase: JobPhase) async throws -> (MeetingFolder, PhoneTranscriber) {
        let folder = try h.meeting()
        try h.save(phase, for: folder)
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        return (folder, transcriber)
    }

    @Test(arguments: ["queued", "a-status-earmark-added-later"])
    func queuedOrUnknownJobShowsWaitingOnly(status: String) async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.job(status))
        h.clock.failNextSleep(with: CancellationError())   // ends the poll after the view
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder) == [.waiting])
    }

    @Test func runningJobShowsTranscribingOnFreshPoll() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.job("running"))
        h.clock.failNextSleep(with: CancellationError())
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder) == [.transcribing])
    }

    @Test func doneViewDoesNotFlickerBackToWaiting() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.scriptDone()
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder) == [.transcribing, .done])
    }

    @Test func fetchingTheResultShowsTranscribing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))   // the result fetch fails once
        h.clock.failNextSleep(with: CancellationError())
        let (folder, _) = try await resume(h, phase: .done)
        #expect(h.statuses(of: folder) == [.transcribing])
    }

    @Test func failedJobNeverShowsTranscribing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.job("failed", error: "boom"))
        h.transport.enqueue(JobScript.deleted())
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder) == [.waiting, .failed(.jobFailed(detail: "boom"))])
    }

    @Test func skippedJobNeverShowsTranscribing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.job("skipped", error: "silent"))
        h.transport.enqueue(JobScript.deleted())
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder) == [.waiting, .done])
    }

    @Test func deletingShowsNoPollingStatus() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.deleted())   // the leftover DELETE, then the meeting uploads again
        let (folder, _) = try await resume(h, phase: .deleting)
        #expect(h.statuses(of: folder) == [.uploading(percent: nil)])
        #expect(h.uploads.started.count == 1)
    }

    @Test func acceptedAnswerShowsWaitingBeforeAnyPollView() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))   // the first poll never gets a view
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.statuses(of: folder).prefix(2) == [.uploading(percent: nil), .waiting])
        #expect(!h.statuses(of: folder).contains(.transcribing))
    }

    @Test func retryingReportChangesNothing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))   // the first poll fails, then waits
        h.clock.failNextSleep(with: CancellationError())
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder).isEmpty)
    }

    @Test func resubmittingReportChangesNothing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        h.transport.enqueue(JobScript.error(404, "no such job"))          // earmark lost the job: the runner resubmits
        h.transport.enqueue(failure: URLError(.notConnectedToInternet))   // the resubmit gets no answer, then waits
        h.clock.failNextSleep(with: CancellationError())
        let (folder, _) = try await resume(h, phase: .waiting)
        #expect(h.statuses(of: folder).isEmpty)
    }
}
