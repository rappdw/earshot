import Foundation
import Testing
import EarshotCore

struct TranscribeAgainFilesTests {
    private func folder() throws -> (MeetingFolder, URL) {
        let dir = try RepoFiles.temporaryDirectory()
        return (MeetingFolder(url: dir), dir)
    }

    private func write(_ text: String, _ name: String, in folder: MeetingFolder) throws {
        try Data(text.utf8).write(to: folder.fileURL(name))
    }

    private func read(_ name: String, in folder: MeetingFolder) -> String? {
        (try? Data(contentsOf: folder.fileURL(name))).map { String(decoding: $0, as: UTF8.self) }
    }

    private func names(_ folder: MeetingFolder) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted()
    }

    private func mixDocument(_ folder: MeetingFolder) throws -> TranscriptDocument {
        let data = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json"))
        return try TranscriptDocument(data: data)
    }

    // MARK: Names

    @Test func namesFollowTheNumbering() {
        #expect(MeetingFolder.keptTranscriptJSONName(1) == "earlier-transcript.json")
        #expect(MeetingFolder.keptTranscriptMarkdownName(1) == "earlier-transcript.md")
        #expect(MeetingFolder.keptTranscriptJSONName(2) == "earlier-transcript-2.json")
        #expect(MeetingFolder.keptTranscriptMarkdownName(99) == "earlier-transcript-99.md")
        #expect(MeetingFolder.transcribeAgainMarkerFileName == ".earshot-transcribe-again")
        #expect(MeetingFolder.earlierNotesFileName == ".earshot-earlier-notes")
    }

    // MARK: Keeping

    @Test func keepCopiesBothFilesByteForByte() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("{\"a\": 1}\r\n", "transcript.json", in: f)
        try write("# md \u{1F600}\n", "transcript.md", in: f)
        let kept = try f.keepTranscript()
        #expect(kept == KeptTranscript(number: 1, jsonName: "earlier-transcript.json",
                                       markdownName: "earlier-transcript.md"))
        #expect(read("earlier-transcript.json", in: f) == "{\"a\": 1}\r\n")
        #expect(read("earlier-transcript.md", in: f) == "# md \u{1F600}\n")
        #expect(read("transcript.json", in: f) == "{\"a\": 1}\r\n")
        #expect(read("transcript.md", in: f) == "# md \u{1F600}\n")
    }

    @Test func secondKeepNeverOverwrites() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("other json", "earlier-transcript.json", in: f)
        try write("other md", "earlier-transcript.md", in: f)
        try write("new json", "transcript.json", in: f)
        try write("new md", "transcript.md", in: f)
        let kept = try f.keepTranscript()
        #expect(kept.number == 2)
        #expect(read("earlier-transcript.json", in: f) == "other json")
        #expect(read("earlier-transcript.md", in: f) == "other md")
        #expect(read("earlier-transcript-2.json", in: f) == "new json")
        #expect(read("earlier-transcript-2.md", in: f) == "new md")
    }

    @Test func identicalNewestPairIsReused() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("j", "transcript.json", in: f)
        try write("m", "transcript.md", in: f)
        let first = try f.keepTranscript()
        let again = try f.keepTranscript()
        #expect(first == again)
        #expect(f.keptTranscriptNumbers() == [1])
        #expect(names(f).filter { $0.hasPrefix(".") }.isEmpty)
    }

    @Test func keepWithoutMarkdown() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("j", "transcript.json", in: f)
        let kept = try f.keepTranscript()
        #expect(kept.markdownName == nil)
        #expect(names(f) == ["earlier-transcript.json", "transcript.json"])
        // Both absent counts as equal: the pair is reused.
        #expect(try f.keepTranscript() == kept)
        #expect(names(f) == ["earlier-transcript.json", "transcript.json"])
    }

    @Test func numbersFollowTheHighest() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("a", "earlier-transcript.json", in: f)
        try write("c", "earlier-transcript-3.json", in: f)
        try write("now", "transcript.json", in: f)
        #expect(f.keptTranscriptNumbers() == [1, 3])
        #expect(try f.keepTranscript().number == 4)
        #expect(names(f).contains("earlier-transcript-4.json"))
        #expect(!names(f).contains("earlier-transcript-2.json"))
    }

    @Test func noFreeNameAfter99() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        for n in 1...MeetingFolder.keptTranscriptLimit {
            try write("old \(n)", MeetingFolder.keptTranscriptJSONName(n), in: f)
        }
        try write("now", "transcript.json", in: f)
        #expect(throws: TranscribeAgainFileError.noFreeName) { try f.keepTranscript() }
        #expect(read("transcript.json", in: f) == "now")
        #expect(names(f).count == MeetingFolder.keptTranscriptLimit + 1)
    }

    @Test func markdownDifferenceMakesANewPair() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("j", "transcript.json", in: f)
        try write("m", "transcript.md", in: f)
        try f.keepTranscript()
        try write("edited by hand", "transcript.md", in: f)
        #expect(try f.keepTranscript().number == 2)
        #expect(read("earlier-transcript.md", in: f) == "m")
        #expect(read("earlier-transcript-2.md", in: f) == "edited by hand")
    }

    @Test func noTranscriptThrows() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: TranscribeAgainFileError.noTranscript) { try f.keepTranscript() }
        try FileManager.default.createDirectory(at: f.fileURL("transcript.json"), withIntermediateDirectories: true)
        #expect(throws: TranscribeAgainFileError.noTranscript) { try f.keepTranscript() }
    }

    // MARK: The request

    @Test func requestFileIsAFileNotADirectory() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!f.isTranscribeAgainRequested)
        try FileManager.default.createDirectory(at: f.fileURL(".earshot-transcribe-again"),
                                                withIntermediateDirectories: true)
        #expect(!f.isTranscribeAgainRequested)
        try f.clearTranscribeAgain()
        #expect(FileManager.default.fileExists(atPath: f.fileURL(".earshot-transcribe-again").path))
        try FileManager.default.removeItem(at: f.fileURL(".earshot-transcribe-again"))
        try f.markTranscribeAgain()
        #expect(f.isTranscribeAgainRequested)
        #expect(read(".earshot-transcribe-again", in: f) == "")
        try f.clearTranscribeAgain()
        #expect(!f.isTranscribeAgainRequested)
        try f.clearTranscribeAgain()
    }

    @Test func markInAMissingFolderThrows() {
        let f = MeetingFolder(url: FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID())"))
        #expect(throws: (any Error).self) { try f.markTranscribeAgain() }
    }

    // MARK: The summary line

    @Test func earlierSummaryNeedsMixTranscript() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("## Notes\n", "notes.md", in: f)
        try f.recordEarlierNotes()
        #expect(read(".earshot-earlier-notes", in: f) == PortableSHA256.hexDigest(Data("## Notes\n".utf8)) + "\n")
        let mix = try mixDocument(f)
        #expect(f.summaryIsFromEarlierTranscript(mix))
        let both = try TranscriptDocument(
            data: Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/both.transcript.json")))
        #expect(!f.summaryIsFromEarlierTranscript(both))
        #expect(!f.summaryIsFromEarlierTranscript(nil))
    }

    @Test func earlierSummaryNeedsNoRequest() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("notes", "notes.md", in: f)
        try f.recordEarlierNotes()
        let mix = try mixDocument(f)
        try f.markTranscribeAgain()
        #expect(!f.summaryIsFromEarlierTranscript(mix))
        try f.clearTranscribeAgain()
        #expect(f.summaryIsFromEarlierTranscript(mix))
    }

    @Test func earlierSummaryGoesWhenNotesChange() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("notes", "notes.md", in: f)
        try f.recordEarlierNotes()
        let mix = try mixDocument(f)
        try write("notes\n_generated by earshot (earmark/m) 2026-12-08T10:00:01+00:00_\n", "notes.md", in: f)
        #expect(!f.summaryIsFromEarlierTranscript(mix))
        try FileManager.default.removeItem(at: f.fileURL("notes.md"))
        #expect(!f.summaryIsFromEarlierTranscript(mix))
        try write("garbage", ".earshot-earlier-notes", in: f)
        try write("notes", "notes.md", in: f)
        #expect(!f.summaryIsFromEarlierTranscript(mix))
    }

    @Test func noNotesRemovesTheRecord() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try write("stale", ".earshot-earlier-notes", in: f)
        try f.recordEarlierNotes()
        #expect(!names(f).contains(".earshot-earlier-notes"))
        try f.recordEarlierNotes()
    }

    // MARK: Settling

    @Test func settleWithoutRequestIsNone() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        #expect(f.settleTranscribeAgain() == .none)
    }

    @Test func settleKeepsTheRequestWhileTheTranscriptIsEarlierOrMissing() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try f.markTranscribeAgain()
        #expect(f.settleTranscribeAgain() == .pending)
        try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("call-transcript/both.transcript.json"))
            .write(to: f.fileURL("transcript.json"))
        #expect(f.settleTranscribeAgain() == .pending)
        #expect(f.isTranscribeAgainRequested)
    }

    @Test func settleClearsAStaleRequest() throws {
        let (f, dir) = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let mix = try mixDocument(f)
        try f.writeTranscript(mix)
        try f.markTranscribeAgain()
        #expect(f.settleTranscribeAgain() == .finished(repairedMarkdown: false))
        #expect(!f.isTranscribeAgainRequested)
    }
}
