import Foundation
import Testing
import EarshotCore

struct MacMeetingDetailTests {
    private typealias F = LibraryFixtures
    private let name = "2026-11-20_140000_vendor-call"

    private func business(_ dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func load(_ key: String, _ dir: URL) -> MacMeetingDetail? {
        MacMeetingDetail.load(key: key, root: dir, timeZone: MacLibraryFixtures.utc)
    }

    @Test func transcriptFromJSONAsPlainLines() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: name)
            let detail = try #require(load(name, dir))
            guard case .page(let page) = detail.transcript else {
                Issue.record("expected a page")
                return
            }
            #expect(page.lines.count == 3)
            #expect(detail.transcript.displayText == MacLibraryFixtures.oldTranscriptText)
            #expect(detail.transcript.hasTranscript)
            #expect(detail.durationText == "1:30")
            #expect(detail.context == nil)
            #expect(detail.key == name)
            #expect(detail.folderName == name)
        }
    }

    @Test func remoteNumberedSpeakersShownVerbatim() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: try business(dir), name: name)
            let detail = try #require(load("business/" + name, dir))
            let text = detail.transcript.displayText
            #expect(text.contains("REMOTE-1: hello there"))
            #expect(text.contains("REMOTE-2: right then"))
            #expect(text.contains("YOU: hi, thanks"))
            #expect(detail.context == .business)
        }
    }

    @Test func notesVerbatim() throws {
        try F.withDirectory { dir in
            let notes = "## Summary\r\n- one  \n\n\t- two *bold* \n"
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: name, notes: notes)
            let detail = try #require(load(name, dir))
            #expect(detail.notes == .text(notes))
            #expect(detail.notes.displayText == notes)
            #expect(detail.notes.hasNotes)
        }
    }

    @Test func noNotesAndUnreadableNotes() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: name, notes: nil)
            let none = try #require(load(name, dir))
            #expect(none.notes == .none)
            #expect(none.notes.displayText == "There is no summary yet.")
            #expect(!none.notes.hasNotes)
            try Data([0xFF, 0xFE, 0x41]).write(to: dir.appendingPathComponent(name).appendingPathComponent("notes.md"))
            let bad = try #require(load(name, dir))
            #expect(bad.notes == .unreadable)
            #expect(bad.notes.displayText == "The summary could not be read.")
        }
    }

    @Test func titleComesFromMeetingJSON() throws {
        try F.withDirectory { dir in
            let url = try MacLibraryFixtures.cliCallMeeting(in: dir, name: name, title: "Before")
            let before = try #require(load(name, dir))
            #expect(before.title == "Before")
            let renamed = try MeetingRename.rename(MeetingFolder(url: url), to: "After")
            #expect(renamed == "After")
            let after = try #require(load(name, dir))
            #expect(after.title == "After")
            #expect(after.folderName == name)
        }
    }

    @Test func titleFallsBackToFolderName() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: name, title: nil)
            let detail = try #require(load(name, dir))
            #expect(detail.title == name)
        }
    }

    @Test func markdownOnlyMeetingShowsTranscriptMarkdown() throws {
        try F.withDirectory { dir in
            let markdown = "# Transcript - Old\n\n**[00:00:01] A:** words <b>x</b>\n"
            try MacLibraryFixtures.markdownOnlyMeeting(in: dir, name: name, markdown: markdown)
            let detail = try #require(load(name, dir))
            #expect(detail.transcript == .markdown(markdown))
            #expect(detail.transcript.displayText == markdown)
            #expect(detail.transcript.hasTranscript)
            #expect(detail.notices.isEmpty)
        }
    }

    @Test func unreadableJSONFallsBackToMarkdown() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.markdownOnlyMeeting(in: dir, name: name, markdown: "the markdown\n")
            try Data("{ not json".utf8).write(to: dir.appendingPathComponent(name).appendingPathComponent("transcript.json"))
            let detail = try #require(load(name, dir))
            #expect(detail.transcript == .markdown("the markdown\n"))
        }
    }

    @Test func unreadableJSONWithoutMarkdownIsUnreadable() throws {
        try F.withDirectory { dir in
            try F.meeting(name, in: dir, files: ["transcript.json": Data("{ not json".utf8)])
            let detail = try #require(load(name, dir))
            #expect(detail.transcript == .unreadable)
            #expect(detail.transcript.displayText == "The transcript could not be read.")
            #expect(!detail.transcript.hasTranscript)
        }
    }

    @Test func markdownThatIsNotUTF8IsUnreadable() throws {
        try F.withDirectory { dir in
            try F.meeting(name, in: dir, record: F.record(title: "T", startedAt: nil, endedAt: nil, durationSec: nil),
                          files: ["transcript.md": Data([0xFF, 0xFE, 0x41])])
            let detail = try #require(load(name, dir))
            #expect(detail.transcript == .unreadable)
        }
    }

    @Test func noTranscriptSaysSo() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: name, transcribed: false, notes: nil)
            let detail = try #require(load(name, dir))
            #expect(detail.transcript == .none)
            #expect(detail.transcript.displayText == "There is no transcript yet.")
            #expect(!detail.transcript.hasTranscript)
        }
    }

    @Test func skipNoticesFromCallTranscript() throws {
        try F.withDirectory { dir in
            let json = """
            {"schema": 1, "title": "T", "segments": [{"start": 1, "end": 2, "speaker": "REMOTE", "text": "hi"}],
             "channels": {"transcribed": ["far"], "skipped": {"near": "silent (peak -91.0 dB)"}}}
            """
            try F.meeting(name, in: dir, record: F.record(title: "T", startedAt: nil, endedAt: nil, durationSec: 5),
                          files: ["transcript.json": Data(json.utf8)])
            let detail = try #require(load(name, dir))
            #expect(detail.notices == ["Your microphone was silent."])
        }
    }

    @Test func detailIsNilWhenFolderGone() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: name)
            #expect(load("2026-01-01_000000_none", dir) == nil)
            #expect(load("business/" + name, dir) == nil)
            #expect(load("../" + name, dir) == nil)
            #expect(load("", dir) == nil)
            try FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            #expect(load(name, dir) == nil)
        }
    }

    @Test func detailIsNilForAKeyThatLeavesTheRoot() throws {
        try F.withDirectory { dir in
            let root = dir.appendingPathComponent("Meetings", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: "outside")
            #expect(load("../outside", root) == nil)
            #expect(load("business/../../outside", root) == nil)
            #expect(load("outside", root) == nil)
        }
    }

    @Test func detailCarriesThePointer() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: try business(dir), name: name)
            let detail = try #require(load("business/" + name, dir))
            #expect(detail.recordingPointer == "**Recording**: " + dir.standardizedFileURL.path + "/business/" + name + "/")
            #expect(detail.folderURL.standardizedFileURL.path == dir.standardizedFileURL.path + "/business/" + name)
        }
    }

    @Test func linksMarkdownAndHTMLPassThroughVerbatim() throws {
        try F.withDirectory { dir in
            let tricky = "[x](https://earmark.example.invalid) <script>alert(1)</script> https://192.0.2.1 **b** `c`"
            try F.meeting(name, in: dir, record: F.record(title: "T", startedAt: nil, endedAt: nil, durationSec: 5),
                          files: ["transcript.json": F.transcriptJSON(segments: [("ROOM", 1, tricky)]),
                                  "notes.md": Data((tricky + "\n").utf8)])
            let detail = try #require(load(name, dir))
            #expect(detail.transcript.displayText == "[00:00:01] " + tricky)
            #expect(detail.notes.displayText == tricky + "\n")
        }
    }
}
