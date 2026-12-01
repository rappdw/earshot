import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberUploadTests {
    @Test func passStartsBackgroundUpload() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        await transcriber.runPass()

        let started = h.uploads.started
        #expect(started.count == 1)
        let first = try #require(started.first)
        #expect(first.request.method == .post)
        #expect(first.request.url.path == "/v1/transcriptions")
        guard case .file(let body) = first.request.body else {
            Issue.record("the upload body is not a staged file")
            return
        }
        #expect(body.deletingLastPathComponent().standardizedFileURL.path == h.staging.standardizedFileURL.path)
        #expect(first.bodyBytes?.isEmpty == false)
        #expect(first.ticket.slot == "far")

        let state = try #require(h.savedState(folder))
        #expect(state.phase == .submitting)
        #expect(state.key == first.ticket.meeting)
        #expect(h.transport.requests.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .uploading(percent: nil))
    }

    @Test func unfinishedRecordingIsNotUploaded() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        #expect(h.uploads.started.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .notNeeded)
        #expect(h.savedState(folder) == nil)
    }

    @Test func transcribedMeetingIsNotUploaded() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try Data("{}".utf8).write(to: folder.fileURL("transcript.json"))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        #expect(h.uploads.started.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .done)
    }

    @Test(arguments: [0, 43, 1023]) func shortAudioIsNotUploaded(size: Int) async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting(audioBytes: size, format: "wav")
        let transcriber = h.transcriber()
        await transcriber.runPass()
        #expect(h.uploads.started.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .notNeeded)
    }

    @Test func ignoredMeetingIsNotUploaded() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try Data().write(to: folder.fileURL(MeetingFolder.ignoreMarkerFileName))
        let transcriber = h.transcriber()
        await transcriber.runPass()
        #expect(h.uploads.started.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .notNeeded)
    }

    @Test func notSetUpDoesNothing() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        _ = try h.meeting()
        h.configured = false
        let transcriber = h.transcriber()
        await transcriber.runPass()
        #expect(h.uploads.started.isEmpty)
        #expect(h.statuses.isEmpty)
        let statuses = await transcriber.statuses()
        #expect(statuses.isEmpty)
    }

    @Test func ticketNamesNoFolder() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting(title: "Weekly sync")
        let ticket = try await h.upload(h.transcriber())
        let description = ticket.taskDescription
        #expect(!description.contains(folder.name))
        #expect(!description.contains("weekly-sync"))
        #expect(!description.contains("Weekly sync"))
        #expect(ticket.meeting == h.savedState(folder)?.key)
        #expect(ticket.meeting.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil)
    }

    @Test func passSweepsOrphanBodies() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let orphan = h.staging.appendingPathComponent("orphan.body")
        let kept = h.staging.appendingPathComponent("kept.body")
        try Data("a".utf8).write(to: orphan)
        try Data("b".utf8).write(to: kept)
        let prepared = PreparedUpload(
            request: HTTPRequest(method: .post, url: URL(string: "https://earmark.example.invalid/v1/transcriptions")!, body: .file(kept)),
            bodyURL: kept, contentLength: 1)
        let ticket = try #require(UploadTicket(upload: prepared, meeting: "0123456789abcdef", slot: "far",
                                               stagingDirectory: h.staging, createdAt: h.clock.now()))
        h.uploads.inFlight = [ticket]
        await h.transcriber().runPass()
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: kept.path))
    }

    @Test func changedGlossaryStartsOver() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        try h.save(.waiting, for: folder)
        let oldKey = try h.key(folder)
        h.settings = EarshotSettings(glossary: "Alex, earmark")
        h.transport.enqueue(JobScript.deleted())

        await h.transcriber().runPass()
        #expect(h.calls == ["DELETE /v1/jobs/\(TestEnv.jobID.rawValue)"])
        #expect(h.uploads.started.count == 1)
        let ticket = try #require(h.uploads.started.first?.ticket)
        #expect(ticket.meeting != oldKey)
        #expect(h.savedState(folder)?.phase == .submitting)
        #expect(h.savedState(folder)?.key == ticket.meeting)
    }

    @Test func startFailureIsHeldAsCouldNotStage() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        h.uploads.failNextStart = true
        let transcriber = h.transcriber()
        await transcriber.runPass()
        var statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .failed(.couldNotStage))
        #expect(h.uploads.started.isEmpty)
        #expect(TestEnv.contents(h.staging).isEmpty)

        await transcriber.runPass()   // held: shown again, nothing started
        #expect(h.uploads.started.isEmpty)
        await transcriber.retry(folderName: folder.name)
        #expect(h.uploads.started.count == 1)
        statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .uploading(percent: nil))
    }
}
