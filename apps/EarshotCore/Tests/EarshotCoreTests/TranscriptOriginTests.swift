import Foundation
import Testing
import EarshotCore

struct TranscriptOriginTests {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/\(name)"))
    }

    private func folder(_ data: Data?, in dir: URL) throws -> MeetingFolder {
        if let data { try data.write(to: dir.appendingPathComponent("transcript.json")) }
        return MeetingFolder(url: dir)
    }

    private func origin(_ data: Data?, in dir: URL) throws -> TranscriptOrigin {
        TranscriptOrigin.of(try folder(data, in: dir))
    }

    @Test func fixturesDecideFromTheHead() throws {
        for name in ["mix.transcript.json", "both.transcript.json", "skipped-far.transcript.json"] {
            let data = try fixture(name)
            let document = try TranscriptDocument(data: data)
            #expect(TranscriptOrigin.probe(head: data) == TranscriptOrigin(document), "\(name)")
        }
        #expect(try TranscriptOrigin(TranscriptDocument(data: fixture("mix.transcript.json"))) == .mix)
        #expect(try TranscriptOrigin(TranscriptDocument(data: fixture("both.transcript.json"))) == .earlier)
    }

    @Test func ofReadsTheFilesByTheHead() throws {
        let mix = try fixture("mix.transcript.json")
        let both = try fixture("both.transcript.json")
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(mix, in: dir) == .mix)
            #expect(try origin(both, in: dir) == .earlier)
        }
    }

    @Test func compactJSONFallsBackToTheParser() throws {
        let compact = try JSONSerialization.data(
            withJSONObject: try JSONSerialization.jsonObject(with: try fixture("mix.transcript.json")))
        #expect(TranscriptOrigin.probe(head: compact) == nil)
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(compact, in: dir) == .mix)
        }
    }

    @Test func titleQuotingNearAudioIsNotMix() throws {
        let text = String(decoding: try fixture("both.transcript.json"), as: UTF8.self)
            .replacingOccurrences(of: "\"title\": \"Weekly sync\"",
                                  with: "\"title\": \"x\\n  }\\n  \\\"channels\\\": {\\n    \\\"near_audio\\\": \\\"mix\\\"\"")
        #expect(text.contains("near_audio"))
        let data = Data(text.utf8)
        #expect(TranscriptOrigin.probe(head: data) == .earlier)
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(data, in: dir) == .earlier)
        }
    }

    @Test func headWithoutSegmentsFallsBack() throws {
        let text = String(decoding: try fixture("mix.transcript.json"), as: UTF8.self)
            .replacingOccurrences(of: "\"title\": \"Weekly sync\"",
                                  with: "\"title\": \"" + String(repeating: "a", count: 70 * 1024) + "\"")
        let data = Data(text.utf8)
        #expect(data.count > TranscriptOrigin.headLimit)
        #expect(TranscriptOrigin.probe(head: data.prefix(TranscriptOrigin.headLimit)) == nil)
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(data, in: dir) == .mix)
        }
    }

    @Test func otherNearAudioValueFallsBack() throws {
        let text = String(decoding: try fixture("mix.transcript.json"), as: UTF8.self)
            .replacingOccurrences(of: "\"near_audio\": \"mix\"", with: "\"near_audio\": \"other\"")
        let data = Data(text.utf8)
        #expect(TranscriptOrigin.probe(head: data) == nil)
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(data, in: dir) == .earlier)
        }
    }

    @Test func missingIsNone() throws {
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(nil, in: dir) == .none)
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("transcript.json"),
                                                    withIntermediateDirectories: true)
            #expect(TranscriptOrigin.of(MeetingFolder(url: dir)) == .none)
        }
    }

    @Test func brokenJSONIsUnreadable() throws {
        let dir = try RepoFiles.temporaryDirectory(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            #expect(try origin(Data("{ nope".utf8), in: dir) == .unreadable)
            #expect(try origin(Data(), in: dir) == .unreadable)
        }
    }
}
