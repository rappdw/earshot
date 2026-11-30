import Foundation
import Testing
import EarshotCore

struct SummaryInputTests {
    private func withFolder(_ body: (MeetingFolder) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(MeetingFolder(url: dir))
    }

    private func put(_ text: String, _ name: String, in folder: MeetingFolder) throws {
        try Data(text.utf8).write(to: folder.fileURL(name))
    }

    private func pipelineNames() throws -> [String] {
        try MeetingFixtures.cases("pipeline").map { $0.string("name") }
    }

    @Test func markdownInputMatchesFixtures() throws {
        for name in try pipelineNames() {
            try withFolder { folder in
                try Data(try MeetingFixtures.data("pipeline/\(name)/transcript.md")).write(to: folder.fileURL("transcript.md"))
                let input = try #require(try folder.summaryInput())
                try MeetingFixtures.expect(input, equals: "pipeline/\(name)/summary-input-md.txt")
            }
        }
    }

    @Test func jsonInputMatchesFixtures() throws {
        for name in try pipelineNames() {
            try withFolder { folder in
                try Data(try MeetingFixtures.data("pipeline/\(name)/transcript.json")).write(to: folder.fileURL("transcript.json"))
                let input = try #require(try folder.summaryInput())
                try MeetingFixtures.expect(input, equals: "pipeline/\(name)/summary-input-json.txt")
            }
        }
    }

    @Test func markdownWins() throws {
        try withFolder { folder in
            try put("{\"segments\": [{\"speaker\": \"A\", \"text\": \"json\"}]}", "transcript.json", in: folder)
            #expect(try folder.summaryInput() == "A: json")
            try put("# md\n", "transcript.md", in: folder)
            #expect(try folder.summaryInput() == "# md\n")
        }
    }

    @Test func universalNewlines() throws {
        try withFolder { folder in
            try put("a\r\nb\rc\n\r\rd", "transcript.md", in: folder)
            #expect(try folder.summaryInput() == "a\nb\nc\n\n\nd")
        }
    }

    @Test func speakerFallbacks() throws {
        try withFolder { folder in
            try put("""
            {"segments": [{"text": " one "}, {"speaker": null, "text": "two"}, {"speaker": 7, "text": "three"},
                          {"speaker": "S", "text": "  "}, {"speaker": "S", "text": 5}, "x", {"speaker": true, "text": "four"}]}
            """, "transcript.json", in: folder)
            #expect(try folder.summaryInput() == "?: one\nNone: two\n7: three\nTrue: four")
        }
    }

    @Test func noTranscriptIsNil() throws {
        try withFolder { folder in
            #expect(try folder.summaryInput() == nil)
            try put("{\"segments\": []}", "transcript.json", in: folder)
            #expect(try folder.summaryInput() == "")
        }
    }

    @Test func invalidUTF8Throws() throws {
        try withFolder { folder in
            try Data([0x61, 0xFF]).write(to: folder.fileURL("transcript.md"))
            #expect(throws: MeetingFolderError.self) { try folder.summaryInput() }
            try FileManager.default.removeItem(at: folder.fileURL("transcript.md"))
            try Data([0x7B, 0xFF]).write(to: folder.fileURL("transcript.json"))
            #expect(throws: MeetingFolderError.self) { try folder.summaryInput() }
            try put("[]", "transcript.json", in: folder)
            #expect(throws: MeetingFolderError.self) { try folder.summaryInput() }
            try put("{\"segments\": 3}", "transcript.json", in: folder)
            #expect(throws: MeetingFolderError.self) { try folder.summaryInput() }
        }
    }

    @Test func byteOrderMarkStays() throws {
        try withFolder { folder in
            try Data([0xEF, 0xBB, 0xBF, 0x61]).write(to: folder.fileURL("transcript.md"))
            #expect(try folder.summaryInput() == "\u{FEFF}a")
        }
    }
}
