import Foundation
import Testing
import EarshotCore

struct MacTranscriberTranscribeAgainRecoveryTests {
    private let id = TestEnv.jobID

    private func mixJSON() throws -> Data {
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json"))
    }

    @Test func quitWhileWaitingResumesWithoutResubmitting() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let old = h.bytes(folder, "transcript.json")
        try h.requestTranscribeAgain(folder)
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .waiting)
        h.answerEveryCall()
        await h.settle(h.transcriber())
        #expect(!h.calls.contains("POST /v1/calls"))
        #expect(h.calls.contains("GET /v1/jobs/\(id.rawValue)/transcript"))
        #expect(h.calls.contains("DELETE /v1/jobs/\(id.rawValue)"))
        #expect(h.isFromMix(folder))
        #expect(h.bytes(folder, "earlier-transcript.json") == old)
        #expect(h.keptNames(folder).count == 2)
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
    }

    @Test func quitAfterAnswerFetchesAgain() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .done)
        h.answerEveryCall()
        await h.settle(h.transcriber())
        #expect(!h.calls.contains("POST /v1/calls"))
        let transcript = try #require(h.calls.firstIndex(of: "GET /v1/jobs/\(id.rawValue)/transcript"))
        let delete = try #require(h.calls.firstIndex(of: "DELETE /v1/jobs/\(id.rawValue)"))
        #expect(transcript < delete)
        #expect(h.isFromMix(folder))
        #expect(!h.exists(folder, ".earmark.json"))
    }

    @Test func quitBetweenJSONAndMarkdownIsRepaired() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        let oldMarkdown = h.bytes(folder, "transcript.md")
        try h.requestTranscribeAgain(folder)
        // The json was replaced; the quit came before the md was.
        try mixJSON().write(to: folder.fileURL("transcript.json"))
        #expect(h.bytes(folder, "transcript.md") == oldMarkdown)
        try h.save(folder, slot: "call", key: try h.callKey(folder), phase: .done)
        h.answerEveryCall()
        await h.settle(h.transcriber())
        let document = try #require(try folder.readTranscript())
        #expect(h.bytes(folder, "transcript.md") == Data(document.markdown(folderName: folder.name).utf8))
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.calls == ["DELETE /v1/jobs/\(id.rawValue)"])
        #expect(h.keptNames(folder) == ["earlier-transcript.json", "earlier-transcript.md"])
        #expect(h.sink.entries.map(\.message).contains("transcript.md rewritten after transcribing again"))
    }

    @Test func foreignMarkdownIsNotRepaired() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try h.requestTranscribeAgain(folder)
        try mixJSON().write(to: folder.fileURL("transcript.json"))
        try Data("written by hand".utf8).write(to: folder.fileURL("transcript.md"))
        await h.settle(h.transcriber())
        #expect(h.bytes(folder, "transcript.md") == Data("written by hand".utf8))
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.calls.isEmpty)
    }

    @Test func staleRequestIsCleared() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.oldCall()
        try mixJSON().write(to: folder.fileURL("transcript.json"))
        let document = try #require(try folder.readTranscript())
        let markdown = Data(document.markdown(folderName: folder.name).utf8)
        try markdown.write(to: folder.fileURL("transcript.md"))
        try folder.markTranscribeAgain()
        await h.settle(h.transcriber())
        #expect(!h.exists(folder, ".earshot-transcribe-again"))
        #expect(h.bytes(folder, "transcript.md") == markdown)
        #expect(h.calls.isEmpty)
        #expect(h.keptNames(folder).isEmpty)
    }

    @Test func requestSurvivesARelaunchWithNothingElse() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.cliWavCall()
        try h.oldCallTranscript(folder)
        try h.requestTranscribeAgain(folder)
        // A first transcriber is dropped without a pass; a new one finds the request on disk.
        _ = h.transcriber()
        h.transport.enqueue(CallScript.whoami("1.3"))
        try h.scriptCallDone()
        await h.settle(h.transcriber(converter: FakeUploadConverter(), callAudio: FakeCallAudio()))
        #expect(h.isFromMix(folder))
    }
}
