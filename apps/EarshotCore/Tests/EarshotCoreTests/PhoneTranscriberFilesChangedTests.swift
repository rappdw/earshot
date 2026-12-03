import Foundation
import Testing
import EarshotCore

struct PhoneTranscriberFilesChangedTests {
    @Test func finishedJobCallsAfterTranscriptAndClear() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        #expect(h.filesChanged.calls.isEmpty)
        h.scriptDone()
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.filesChanged.calls == [.init(folder: folder.name, transcriptExisted: true, jobFileExisted: false)])
    }

    @Test func skippedJobCallsAfterTranscript() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        h.transport.enqueue(JobScript.job("skipped", error: "the audio is silent"))
        h.transport.enqueue(JobScript.deleted())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        #expect(h.filesChanged.calls == [.init(folder: folder.name, transcriptExisted: true, jobFileExisted: false)])
    }

    @Test func resumedFinishCallsAfterStateCleared() async throws {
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
        #expect(h.filesChanged.calls == [.init(folder: folder.name, transcriptExisted: true, jobFileExisted: false)])
    }

    @Test func failedStoreDoesNotCall() async throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let folder = try h.meeting()
        let transcriber = h.transcriber()
        let ticket = try await h.upload(transcriber)
        let blocker = folder.fileURL("transcript.json")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocker.appendingPathComponent("inside"))
        h.transport.enqueue(JobScript.job("done"))
        h.transport.enqueue(JobScript.transcript())
        await transcriber.uploadFinished(ticket, result: h.accepted())
        await transcriber.waitForIdle()
        let statuses = await transcriber.statuses()
        #expect(statuses[folder.name] == .failed(.couldNotSave))
        #expect(h.filesChanged.calls.isEmpty)
    }
}
