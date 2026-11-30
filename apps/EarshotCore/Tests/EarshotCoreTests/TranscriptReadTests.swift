import Foundation
import Testing
import EarshotCore

struct TranscriptReadTests {
    @Test func timestampMatchesFmtTs() {
        let cases: [(Double?, String)] = [
            (nil, "00:00:00"), (0.999, "00:00:00"), (59.5, "00:00:59"), (3599.999, "00:59:59"),
            (3600.0, "01:00:00"), (36000.5, "10:00:00"), (360000.0, "100:00:00"), (-0.5, "00:00:00"),
            (-1.5, "-1:59:59"), (-3601.0, "-2:59:59"), (.nan, "00:00:00"), (.infinity, "00:00:00"),
            (-.infinity, "00:00:00"), (1e30, "00:00:00"),
        ]
        for (value, text) in cases {
            #expect(TranscriptDocument.timestamp(value) == text, "\(String(describing: value))")
        }
    }

    private func document(_ segments: [TranscriptSegment], title: String = "", language: String = "en") -> TranscriptDocument {
        TranscriptDocument(title: title, language: language, languages: ChannelMap(),
                           channels: TranscriptChannels(), warnings: [], generatedAt: "now", segments: segments)
    }

    @Test func markdownSkipsOnlyEmptyText() {
        let md = document([
            TranscriptSegment(speaker: "A", channel: nil, start: 1, end: 2, text: ""),
            TranscriptSegment(speaker: "B", channel: nil, start: 2, end: 3, text: " "),
            TranscriptSegment(speaker: "C", channel: nil, start: nil, end: nil, text: "x"),
        ]).markdown(folderName: "f")
        #expect(md == "# Transcript - f\n\n_earmark - lang en - generated now_\n\n**[00:00:02] B:**  \n\n**[00:00:00] C:** x\n\n")
    }

    @Test func headingFallsBackToFolderName() {
        #expect(document([], title: "Real").markdown(folderName: "folder").hasPrefix("# Transcript - Real\n"))
        #expect(document([]).markdown(folderName: "folder").hasPrefix("# Transcript - folder\n"))
        #expect(document([], language: "").markdown(folderName: "f").contains("lang ? -"))
    }

    @Test func readsWhatItWrites() throws {
        for rel in ["writer/odd-values", "writer/titled", "pipeline/call", "pipeline/in-person", "pipeline/far-skipped"] {
            let data = try MeetingFixtures.data("\(rel)/transcript.json")
            let doc = try TranscriptDocument(data: data)
            #expect(doc.schema == 1)
            try MeetingFixtures.expect(doc.jsonText(), equals: "\(rel)/transcript.json")
        }
    }

    @Test func readsOlderRemoteNLabels() throws {
        let text = """
        {"schema": 1, "title": "Old", "backend": "whisperx", "model": "large-v3", "language": "en",
         "segments": [
           {"speaker": "REMOTE-1", "channel": "far", "start": 1, "end": 2.5, "text": "hello",
            "words": [{"word": "hello", "start": 1.0}]},
           {"speaker": "YOU", "channel": "near", "start": 3.0, "end": 4.0, "text": "hi"}],
         "diarization": {"speakers": 2}}
        """
        let doc = try TranscriptDocument(data: Data(text.utf8))
        #expect(doc.segments.map(\.speaker) == ["REMOTE-1", "YOU"])
        #expect(doc.segments[0].start == 1)
        #expect(doc.model == "large-v3")
        #expect(doc.backend == "whisperx")
        #expect(doc.title == "Old")
    }

    @Test func lenientAboutWrongTypes() throws {
        let text = """
        {"schema": "1", "title": 5, "language": null, "languages": {"far": "de", "x": 3},
         "channels": {"transcribed": ["far", 7], "skipped": {"near": "quiet", "far": 1},
                      "harmonized_drops": "2", "duration_s": {"far": 3.5, "near": "x"}},
         "warnings": ["w", 1], "generated_at": 9,
         "segments": [1, "s", {"speaker": 3, "text": 4, "start": "0", "end": null, "channel": 5}, {}]}
        """
        let doc = try TranscriptDocument(data: Data(text.utf8))
        #expect(doc.schema == nil)
        #expect(doc.title == "")
        #expect(doc.language == "")
        #expect(doc.languages.entries.map(\.channel) == ["far"])
        #expect(doc.channels.transcribed == ["far"])
        #expect(doc.channels.skipped["near"] == "quiet")
        #expect(doc.channels.skipped["far"] == nil)
        #expect(doc.channels.harmonizedDrops == 0)
        #expect(doc.channels.durations["far"] == 3.5)
        #expect(doc.channels.durations["near"] == nil)
        #expect(doc.warnings == ["w"])
        #expect(doc.generatedAt == "")
        #expect(doc.segments.count == 2)
        #expect(doc.segments[0] == TranscriptSegment(speaker: "?", channel: nil, start: nil, end: nil, text: ""))
        let none = try TranscriptDocument(data: Data("{}".utf8))
        #expect(none.segments.isEmpty)
    }

    @Test func rejectsNonObjectTopLevel() {
        #expect(throws: MeetingFolderError.self) { try TranscriptDocument(data: Data("[]".utf8)) }
        #expect(throws: MeetingFolderError.self) { try TranscriptDocument(data: Data("{\"segments\": {}}".utf8)) }
        #expect(throws: JSONParseError.self) { try TranscriptDocument(data: Data("{".utf8)) }
    }

    @Test func channelMapKeepsOrderAndReplaces() {
        var map = ChannelMap<Int>([("b", 1), ("a", 2)])
        map["b"] = 5
        map["c"] = 3
        #expect(map.entries.map(\.channel) == ["b", "a", "c"])
        #expect(map["b"] == 5)
        #expect(map.first == 5)
        #expect(ChannelMap<Int>().isEmpty)
    }
}
