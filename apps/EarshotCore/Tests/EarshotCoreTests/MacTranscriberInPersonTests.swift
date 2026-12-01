import Foundation
import Testing
import EarshotCore

struct MacTranscriberInPersonTests {
    private func document(_ folder: MeetingFolder) throws -> TranscriptDocument {
        let found = try folder.readTranscript()
        return try #require(found)
    }

    @Test func inPersonGoesToTranscriptionsWithSettings() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(glossary: "  Kubernetes, Alex ", language: "DE")
        _ = try h.inPersonMeeting()
        h.scriptSingleDone()
        await h.settle(h.transcriber())
        #expect(Array(h.calls.prefix(1)) == ["POST /v1/transcriptions"])
        #expect(!h.calls.contains("GET /v1/whoami"))
        #expect(!h.calls.contains("POST /v1/calls"))
        let post = try #require(h.indexOfRequest("POST /v1/transcriptions"))
        #expect(Set(try h.partNames(ofRequestAt: post)) == ["initial_prompt", "language", "file"])
        #expect(try h.partText("initial_prompt", ofRequestAt: post) == "Kubernetes, Alex")
        #expect(try h.partText("language", ofRequestAt: post) == "de")
    }

    @Test func inPersonResultIsRoom() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.scriptSingleDone(texts: ["hello", "world"])
        await h.settle(h.transcriber())
        let doc = try document(folder)
        #expect(doc.segments.map(\.text) == ["hello", "world"])
        #expect(doc.segments.map(\.speaker) == ["ROOM", "ROOM"])
        #expect(doc.segments.map(\.channel) == ["far", "far"])
        let markdown = try Data(contentsOf: folder.fileURL("transcript.md"))
        #expect(markdown == Data(doc.markdown(folderName: folder.name).utf8))
        #expect(!h.exists(folder, ".earmark.json"))
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func callMissingNearResultIsRemote() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        try FileManager.default.removeItem(at: folder.fileURL("near_me.flac"))
        h.scriptSingleDone(texts: ["only far"])
        await h.settle(h.transcriber())
        #expect(h.calls.first == "POST /v1/transcriptions")
        #expect(!h.calls.contains("GET /v1/whoami"))
        let doc = try document(folder)
        #expect(doc.segments.map(\.speaker) == ["REMOTE"])
        #expect(doc.segments.map(\.channel) == ["far"])
        #expect(h.farState(folder) == nil)
    }

    @Test func callMissingFarSendsNearWithUserName() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        h.settings = EarshotSettings(userName: "Alex")
        let folder = try h.callMeeting()
        try FileManager.default.removeItem(at: folder.fileURL("far_remote.flac"))
        h.scriptSingleDone(texts: ["only me"])
        await h.settle(h.transcriber())
        #expect(h.calls.first == "POST /v1/transcriptions")
        let doc = try document(folder)
        #expect(doc.segments.map(\.speaker) == ["Alex"])
        #expect(doc.segments.map(\.channel) == ["near"])
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func skippedJobWritesWarningTranscript() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        h.transport.enqueue(JobScript.accepted())
        h.transport.enqueue(JobScript.job("skipped", error: "the audio is silent"))
        h.transport.enqueue(JobScript.deleted())
        await h.settle(h.transcriber())
        let doc = try document(folder)
        #expect(doc.segments.isEmpty)
        #expect(doc.warnings == ["far: earmark skipped the job (the audio is silent)"])
        #expect(h.statuses(of: folder).last == .done)
        #expect(h.notices.count == 1)
        #expect(h.exists(folder, "transcript.md"))
        #expect(!h.exists(folder, ".earmark.json"))
    }
}
