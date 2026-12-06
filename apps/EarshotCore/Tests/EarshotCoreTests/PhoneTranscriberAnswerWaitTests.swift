import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberAnswerWaitTests {
    private func reach100(_ t: PhoneTranscriber, _ h: PhoneHarness) async throws -> UploadTicket {
        let ticket = try await h.upload(t)
        await t.uploadProgress(ticket, sent: 100, expected: 100)
        await t.waitForAnswerTimers()
        return ticket
    }

    private var refused: UploadResult { .response(JobScript.error(413, "too big")) }
    private var sentLogExists: (PhoneHarness) -> Bool { { FileManager.default.fileExists(atPath: $0.sentLogURL.path) } }

    @Test func percentShownWhileBytesAreSent() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let t = h.transcriber()
        let ticket = try await h.upload(t)
        for sent in [Int64(10), 55, 99] { await t.uploadProgress(ticket, sent: sent, expected: 100) }
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .uploading(percent: 10),
                                           .uploading(percent: 55), .uploading(percent: 99)])
        #expect(h.clock.sleeps.isEmpty)
        #expect(!sentLogExists(h))
    }

    @Test func noAnswerForTwoMinutesShowsAwaitingAnswer() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .uploading(percent: 100), .awaitingAnswer])
        #expect(h.clock.sleeps == [120])
        #expect(h.uploads.started.count == 1)
        #expect(h.transport.requests.isEmpty)
        #expect(UploadSentLog(fileURL: h.sentLogURL).load().keys.contains(ticket.id))
    }

    @Test func hundredPercentShownBeforeThreshold() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.clock.failNextSleep(with: CancellationError())
        _ = try await reach100(h.transcriber(), h)
        let statuses = h.statuses(of: folder)
        #expect(statuses.last == .uploading(percent: 100))
        #expect(!statuses.contains(.awaitingAnswer))
    }

    @Test func answerAfterWaitingMovesOnAsNow() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        h.scriptDone()
        await t.uploadFinished(ticket, result: h.accepted())
        await t.waitForIdle()
        let statuses = h.statuses(of: folder)
        #expect(Array(statuses.suffix(4)) == [.awaitingAnswer, .waiting, .transcribing, .done])
        #expect(h.uploads.started.count == 1)
        #expect(!h.calls.contains { $0.hasPrefix("POST") })
        #expect(try folder.readTranscript()?.segments.count == 2)
        #expect(!sentLogExists(h))
    }

    @Test func droppedAnswerAfterWaitingShowsWaitingForEarmark() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        await t.uploadFinished(ticket, result: .noResponse(URLError(.networkConnectionLost)))
        #expect(h.statuses(of: folder).last == .waitingForEarmark(.unreachable))
        #expect(h.uploads.started.count == 1)
    }

    @Test func refusedAnswerAfterWaitingShowsTheFailure() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        await t.uploadFinished(ticket, result: refused)
        #expect(h.statuses(of: folder).last == .failed(.refused(status: 413, detail: "too big")))
        #expect(h.uploads.started.count == 1)
    }

    @Test func answerBeforeThresholdNeverWaits() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.clock.failNextSleep(with: CancellationError())
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        h.scriptDone()
        await t.uploadFinished(ticket, result: h.accepted())
        await t.waitForIdle()
        #expect(h.statuses(of: folder) == [.uploading(percent: nil), .uploading(percent: 100),
                                           .waiting, .transcribing, .done])
    }

    @Test func progressAfterWaitingIsIgnored() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        await t.uploadProgress(ticket, sent: 50, expected: 100)
        #expect(h.statuses(of: folder).last == .awaitingAnswer)
    }

    @Test func lateProgressAfterAnswerChangesNothing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.clock.failNextSleep(with: CancellationError())
        let t = h.transcriber()
        let ticket = try await reach100(t, h)
        await t.uploadFinished(ticket, result: refused)
        await t.uploadProgress(ticket, sent: 100, expected: 100)
        await t.waitForAnswerTimers()
        #expect(h.statuses(of: folder).last == .failed(.refused(status: 413, detail: "too big")))
        #expect(!sentLogExists(h))
        #expect(h.clock.sleeps.count == 1)
    }

    @Test func pendingTimerIsNotWork() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let clock = GatedClock()
        let t = h.transcriber(clock: clock)
        let ticket = try await h.upload(t)
        await t.uploadProgress(ticket, sent: 100, expected: 100)
        #expect(await t.hasWork == false)
        await t.waitForIdle()
        clock.open()
        await t.waitForAnswerTimers()
        #expect(h.statuses(of: folder).last == .awaitingAnswer)
    }

    @Test func answerWhileTimerPendingWins() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let clock = GatedClock()
        let t = h.transcriber(clock: clock)
        let ticket = try await h.upload(t)
        await t.uploadProgress(ticket, sent: 100, expected: 100)
        await t.uploadFinished(ticket, result: refused)
        clock.open()
        await t.waitForAnswerTimers()
        let statuses = h.statuses(of: folder)
        #expect(statuses.last == .failed(.refused(status: 413, detail: "too big")))
        #expect(!statuses.contains(.awaitingAnswer))
    }

    @Test func forgetStopsTheTimer() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let clock = GatedClock()
        let t = h.transcriber(clock: clock)
        let ticket = try await h.upload(t)
        await t.uploadProgress(ticket, sent: 100, expected: 100)
        await t.forget(folderName: folder.name)
        clock.open()
        await t.waitForAnswerTimers()
        let statuses = h.statuses(of: folder)
        #expect(statuses.last == .notNeeded)
        #expect(!statuses.contains(.awaitingAnswer))
        #expect(UploadSentLog(fileURL: h.sentLogURL).load().keys.contains(ticket.id))
    }

    @Test func relaunchResumesTheCountdown() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.clock.failNextSleep(with: CancellationError())
        _ = try await reach100(h.transcriber(), h)
        h.clock.advance(by: 30)
        let before = h.statuses(of: folder).count
        let second = h.transcriber()
        await second.runPass()
        await second.waitForAnswerTimers()
        #expect(Array(h.statuses(of: folder).dropFirst(before)) == [.uploading(percent: 100), .awaitingAnswer])
        #expect(h.clock.sleeps.last == 90)
        #expect(h.uploads.started.count == 1)
    }

    @Test func relaunchAfterThresholdWaitsAtOnce() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.clock.failNextSleep(with: CancellationError())
        _ = try await reach100(h.transcriber(), h)
        h.clock.advance(by: 600)
        let before = h.statuses(of: folder).count
        let sleeps = h.clock.sleeps.count
        let second = h.transcriber()
        await second.runPass()
        await second.waitForAnswerTimers()
        #expect(Array(h.statuses(of: folder).dropFirst(before)) == [.awaitingAnswer])
        #expect(h.clock.sleeps.count == sleeps)
        #expect(h.uploads.started.count == 1)
        #expect(h.transport.requests.isEmpty)
    }

    @Test func relaunchWithoutRecordShowsUploading() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        _ = try await h.upload(h.transcriber())
        let second = h.transcriber()
        await second.runPass()
        await second.waitForAnswerTimers()
        #expect(await second.statuses()[folder.name] == .uploading(percent: nil))
        #expect(h.clock.sleeps.isEmpty)
    }

    @Test func passDropsRecordsOfEndedUploads() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.clock.failNextSleep(with: CancellationError())
        let ticket = try await reach100(h.transcriber(), h)
        #expect(UploadSentLog(fileURL: h.sentLogURL).load().keys.contains(ticket.id))
        h.uploads.finish(ticket)
        let second = h.transcriber()
        await second.runPass()
        #expect(h.uploads.started.count == 2)
        #expect(!UploadSentLog(fileURL: h.sentLogURL).load().keys.contains(ticket.id))
        let status = await second.statuses()[folder.name]
        #expect(status == .uploading(percent: nil))
    }
}
