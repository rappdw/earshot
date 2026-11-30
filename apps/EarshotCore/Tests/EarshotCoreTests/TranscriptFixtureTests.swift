import Foundation
import Testing
import EarshotCore

struct TranscriptFixtureTests {
    @Test func writerCasesMatchFixtures() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cases = try MeetingFixtures.cases("writer")
        #expect(cases.count >= 2)
        for c in cases {
            let folder = try MeetingFixtures.makeFolder(in: dir, named: c.string("folder_name"), meeting: c["meeting"])
            let document = MeetingFixtures.writerDocument(c, title: folder.transcriptTitle())
            try folder.writeTranscript(document)
            let name = c.string("name")
            try MeetingFixtures.expect(try fileBytes(folder.fileURL("transcript.json")), equals: "writer/\(name)/transcript.json")
            try MeetingFixtures.expect(try fileBytes(folder.fileURL("transcript.md")), equals: "writer/\(name)/transcript.md")
        }
    }

    @Test func pipelineCasesMatchFixtures() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cases = try MeetingFixtures.cases("pipeline")
        #expect(cases.count >= 3)
        for c in cases {
            let folder = try MeetingFixtures.makeFolder(in: dir, named: c.string("folder_name"), meeting: c["meeting"])
            let results = try MeetingFixtures.pipelineResults(c, folder: folder)
            let document = folder.makeTranscript(results: results, requestedLanguage: c["language"]?.stringValue,
                                                 generatedAt: c.string("generated_at"))
            try folder.writeTranscript(document)
            let name = c.string("name")
            try MeetingFixtures.expect(try fileBytes(folder.fileURL("transcript.json")), equals: "pipeline/\(name)/transcript.json")
            try MeetingFixtures.expect(try fileBytes(folder.fileURL("transcript.md")), equals: "pipeline/\(name)/transcript.md")
        }
    }

    @Test func fixtureDocumentsHaveTheSpecifiedShape() throws {
        let call = try #require(try MeetingFixtures.json("pipeline/call/transcript.json").objectValue)
        #expect(call["language"]?.stringValue == "de")
        #expect(call["model"]?.isNull == true)
        let speakers = (call["segments"]?.arrayValue ?? []).compactMap { $0.objectValue?["speaker"]?.stringValue }
        // far 0.5, near 1.0, then the tie at 10.0 with near first
        #expect(Array(speakers.prefix(4)) == ["REMOTE", "Alex", "Alex", "REMOTE"])
        let skipped = try #require(try MeetingFixtures.json("pipeline/far-skipped/transcript.json").objectValue)
        #expect(skipped.object("channels").array("transcribed").count == 2)
    }
}
