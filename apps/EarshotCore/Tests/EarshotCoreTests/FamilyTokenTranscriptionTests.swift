import Foundation
import Testing
import EarshotCore

/// A family member's token is revoked or rotated. The app shows the token
/// screen, keeps every file and job, and goes on with the same job after a
/// new token.
struct FamilyTokenTranscriptionTests {
    private let id = TestEnv.jobID
    private let rotatedBearer = "Bearer " + TestEnv.rotatedTokenText

    // MARK: iPhone

    @Test func phoneRevokedTokenKeepsJobAndFiles() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        let stateURL = h.jobFile(folder).fileURL
        let stateBefore = try Data(contentsOf: stateURL)
        let audioBefore = try Data(contentsOf: folder.fileURL("far_remote.flac"))
        let listingBefore = TestEnv.contents(folder.url).sorted()

        h.transport.enqueue(JobScript.error(401, "missing or invalid API token"))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()

        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .waitingForEarmark(.tokenRejected))
        #expect(try Data(contentsOf: stateURL) == stateBefore)
        #expect(try Data(contentsOf: folder.fileURL("far_remote.flac")) == audioBefore)
        #expect(TestEnv.contents(folder.url).sorted() == listingBefore)
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)"])
        #expect(h.uploads.started.isEmpty)
    }

    @Test func phoneRevokedUploadKeepsAudio() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let audioBefore = try Data(contentsOf: folder.fileURL("far_remote.flac"))
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)

        await transcriber.uploadFinished(ticket, result: .response(JobScript.error(401, "missing or invalid API token")))

        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .waitingForEarmark(.tokenRejected))
        #expect(h.savedState(folder)?.phase == .submitting)
        #expect(try Data(contentsOf: folder.fileURL("far_remote.flac")) == audioBefore)
        #expect(h.tokenRejections == 1)
        #expect(h.transport.requests.isEmpty)
    }

    @Test func phoneRotatedTokenResumesSameJob() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        h.transport.enqueue(JobScript.error(401, "missing or invalid API token"))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await transcriber.waitForIdle()

        h.token = TestEnv.rotatedToken
        h.scriptDone()
        await transcriber.runPass()
        await transcriber.waitForIdle()

        let requests = h.transport.requests
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)",
                            "GET /v1/jobs/\(id.rawValue)/transcript", "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(requests.first?.headers["Authorization"] == "Bearer " + TestEnv.tokenText)
        #expect(requests.dropFirst().allSatisfy { $0.headers["Authorization"] == rotatedBearer })
        #expect(requests.allSatisfy { $0.method != .post })
        #expect(h.uploads.started.isEmpty)
        #expect(FileManager.default.fileExists(atPath: folder.fileURL("transcript.json").path))
        let shown = await transcriber.statuses()
        #expect(shown[folder.name] == .done)
    }

    // MARK: Mac

    @Test func macRevokedTokenKeepsJobAndFiles() async throws {
        let h = try MacTranscriberHarness()
        defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        let stateURL = MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: "far")).fileURL
        let stateBefore = try Data(contentsOf: stateURL)
        let audioBefore = try Data(contentsOf: folder.fileURL("far_remote.flac"))
        let listingBefore = h.listing(folder)

        h.transport.enqueue(JobScript.error(401, "missing or invalid API token"))
        await h.settle(h.transcriber())

        #expect(h.statuses(of: folder).last == .waitingForEarmark(.tokenRejected))
        #expect(try Data(contentsOf: stateURL) == stateBefore)
        #expect(try Data(contentsOf: folder.fileURL("far_remote.flac")) == audioBefore)
        #expect(h.listing(folder) == listingBefore)
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)"])
    }

    @Test func macRotatedTokenResumesSameJob() async throws {
        let h = try MacTranscriberHarness()
        defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        h.transport.enqueue(JobScript.error(401, "missing or invalid API token"))
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        #expect(h.statuses(of: folder).last == .waitingForEarmark(.tokenRejected))

        h.token = TestEnv.rotatedToken
        h.transport.enqueue(JobScript.job(id, "done"))
        h.transport.enqueue(JobScript.transcript(id, texts: ["hello", "world"]))
        h.transport.enqueue(JobScript.deleted(id))
        await h.settle(transcriber)

        let requests = h.transport.requests
        #expect(h.calls == ["GET /v1/jobs/\(id.rawValue)", "GET /v1/jobs/\(id.rawValue)",
                            "GET /v1/jobs/\(id.rawValue)/transcript", "DELETE /v1/jobs/\(id.rawValue)"])
        #expect(requests.first?.headers["Authorization"] == "Bearer " + TestEnv.tokenText)
        #expect(requests.dropFirst().allSatisfy { $0.headers["Authorization"] == rotatedBearer })
        #expect(requests.allSatisfy { $0.method != .post })
        #expect(h.exists(folder, "transcript.json"))
        #expect(h.statuses(of: folder).last == .done)
    }
}
