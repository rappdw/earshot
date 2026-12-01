import Foundation
import Testing
import EarshotCore

struct FamilyTokenSummaryTests {
    private let id = TestEnv.jobID

    private func jobURL(_ suffix: String = "") -> String { "/v1/jobs/\(id.rawValue)" + suffix }

    @Test func revokedTokenKeepsSummaryJob() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        let stateURL = h.stateFile(folder).fileURL
        let stateBefore = try Data(contentsOf: stateURL)

        h.transport.enqueue(JobScript.error(401, "missing or invalid API token"))
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()

        #expect(await h.waitForStatus(.waitingForEarmark(.tokenRejected), of: folder))
        #expect(try Data(contentsOf: stateURL) == stateBefore)
        #expect(!FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
        #expect(h.calls == ["GET " + jobURL()])
    }

    @Test func rotatedTokenResumesSummary() async throws {
        let h = try SummaryHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.saveSummary(folder, .waiting)
        h.transport.enqueue(JobScript.error(401, "missing or invalid API token"))
        let summarizer = h.summarizer()
        await summarizer.runPass()
        await summarizer.waitForIdle()
        #expect(await h.waitForStatus(.waitingForEarmark(.tokenRejected), of: folder))

        h.token = TestEnv.rotatedToken
        h.transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        h.transport.enqueue(JobScript.summary(id, text: "## Summary\nWe agreed."))
        h.transport.enqueue(JobScript.deleted(id))
        await summarizer.runPass()
        await summarizer.waitForIdle()

        let requests = h.transport.requests
        #expect(h.calls == ["GET " + jobURL(), "GET " + jobURL(), "GET " + jobURL("/summary"),
                            "DELETE " + jobURL()])
        #expect(requests.first?.headers["Authorization"] == "Bearer " + TestEnv.tokenText)
        #expect(requests.dropFirst().allSatisfy {
            $0.headers["Authorization"] == "Bearer " + TestEnv.rotatedTokenText
        })
        #expect(requests.allSatisfy { $0.method != .post })
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("notes.md").path))
        #expect(h.notesEvents == [folder.name])
        #expect(!h.stateFileExists(folder))
    }
}
