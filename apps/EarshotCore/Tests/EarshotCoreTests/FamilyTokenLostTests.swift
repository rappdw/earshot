import Foundation
import Testing
import EarshotCore

/// A job the token may not read answers 404, as if earmark had lost it. The
/// app sends the work again at most three times, then shows it as lost and
/// leaves it until the user's Retry or Summarize.
struct FamilyTokenLostTests {
    private let id = TestEnv.jobID

    private static func otherHoldersEarmark(_ request: HTTPRequest) -> HTTPResponse {
        request.method == .post ? JobScript.accepted() : JobScript.error(404, "job not found")
    }

    private func posts(_ calls: [String], _ path: String) -> Int {
        calls.filter { $0 == "POST " + path }.count
    }

    // MARK: iPhone

    @Test func phoneOtherHoldersJobEndsLost() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        h.transport.setHandler { Self.otherHoldersEarmark($0) }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()

        #expect(posts(h.calls, "/v1/transcriptions") == 3)
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .failed(.lost))
        let saved = try #require(h.savedState(folder))
        #expect(saved.phase == .failed)
        #expect(saved.resubmits == 3)
    }

    @Test func phoneLostJobStaysLostAcrossPasses() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        h.transport.setHandler { Self.otherHoldersEarmark($0) }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        let requestsAfterLoss = h.transport.requests.count
        let stateAfterLoss = try Data(contentsOf: h.jobFile(folder).fileURL)

        await transcriber.runPass()
        await transcriber.waitForIdle()
        let relaunched = h.transcriber()
        await relaunched.runPass()
        await relaunched.waitForIdle()

        #expect(h.transport.requests.count == requestsAfterLoss)
        #expect(h.uploads.started.isEmpty)
        #expect(try Data(contentsOf: h.jobFile(folder).fileURL) == stateAfterLoss)
        let first = await transcriber.statuses()
        let second = await relaunched.statuses()
        #expect(first[folder.name] == .failed(.lost))
        #expect(second[folder.name] == .failed(.lost))
    }

    @Test func retryStartsALostJobOver() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        h.transport.setHandler { Self.otherHoldersEarmark($0) }
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(h.uploads.started.isEmpty)

        await transcriber.retry(folderName: folder.name)

        #expect(h.uploads.started.count == 1)
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .uploading(percent: nil))
        #expect(h.savedState(folder)?.resubmits == 0)
    }

    // MARK: Mac

    @Test func macOtherHoldersJobEndsLostAndStays() async throws {
        let h = try MacTranscriberHarness()
        defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        h.transport.setHandler { Self.otherHoldersEarmark($0) }
        let transcriber = h.transcriber()
        await h.settle(transcriber)

        #expect(posts(h.calls, "/v1/transcriptions") == 3)
        #expect(h.statuses(of: folder).last == .failed(.lost))
        let saved = try #require(h.farState(folder))
        #expect(saved.phase == .failed)
        #expect(saved.resubmits == 3)

        let requestsAfterLoss = h.transport.requests.count
        await h.settle(transcriber)
        await h.settle(h.transcriber())
        #expect(h.transport.requests.count == requestsAfterLoss)
        #expect(h.statuses(of: folder).last == .failed(.lost))
    }

    // MARK: Summary

    @Test func summaryOtherHoldersJobEndsLostAndStays() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        h.transport.setHandler { request in
            request.method == .post
                ? JobScript.accepted()
                : JobScript.error(404, "job not found")
        }
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()

        #expect(posts(h.calls, "/v1/summaries") == 3)
        let saved = try #require(h.savedState(folder))
        #expect(saved.phase == .failed)
        #expect(saved.resubmits == 3)
        let last = try #require(h.statuses(of: folder).last)
        guard case .failed = last else {
            Issue.record("expected a failed summary status")
            return
        }

        let requestsAfterLoss = h.transport.requests.count
        let stateAfterLoss = try Data(contentsOf: h.stateFile(folder).fileURL)
        await summarizer.runPass()
        await summarizer.waitForIdle()
        let relaunched = h.summarizer()
        await relaunched.runPass()
        await relaunched.waitForIdle()
        #expect(h.transport.requests.count == requestsAfterLoss)
        #expect(try Data(contentsOf: h.stateFile(folder).fileURL) == stateAfterLoss)
        #expect(h.statuses(of: folder).last == last)
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
    }
}
