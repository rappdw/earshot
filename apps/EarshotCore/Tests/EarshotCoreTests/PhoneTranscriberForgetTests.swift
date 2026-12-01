import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberForgetTests {
    private let id = TestEnv.jobID

    @Test func forgetStopsPollAndClearsStatus() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        let before = try #require(h.savedState(folder))
        let gate = GatedTransport()
        let log = TranscriberStatusLog()
        let transcriber = h.transcriber(transport: gate, deletions: nil, log: log)

        await transcriber.runPass()
        await gate.waitForRequest()
        gate.release(with: JobScript.job(id, "running"))
        await gate.waitForRequest()   // the next poll is in flight
        #expect(await log.waitForStatus(.transcribing, of: folder))
        #expect(log.statuses(of: folder) == [.transcribing])
        #expect(await transcriber.hasWork)

        await transcriber.forget(folderName: folder.name)
        #expect(await transcriber.hasWork == false)
        #expect(await transcriber.statuses()[folder.name] == nil)
        #expect(log.statuses(of: folder).last == .notNeeded)
        #expect(gate.requests.count == 2)
        #expect(h.savedState(folder) == before)
    }

    @Test func forgetWithNothingShownReportsNothing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let log = TranscriberStatusLog()
        let transcriber = h.transcriber(transport: GatedTransport(), deletions: nil, log: log)
        await transcriber.forget(folderName: folder.name)
        #expect(log.statuses(of: folder).isEmpty)
        #expect(await transcriber.statuses().isEmpty)
    }

    @Test func forgottenFolderIsPickedUpByTheNextPass() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        let gate = GatedTransport()
        let log = TranscriberStatusLog()
        let transcriber = h.transcriber(transport: gate, deletions: nil, log: log)
        await transcriber.runPass()
        await gate.waitForRequest()
        await transcriber.forget(folderName: folder.name)
        #expect(await transcriber.hasWork == false)

        await transcriber.runPass()
        await gate.waitForRequest()
        #expect(gate.requests.count == 2)
        #expect(await transcriber.hasWork)
        await transcriber.forget(folderName: folder.name)
    }
}
