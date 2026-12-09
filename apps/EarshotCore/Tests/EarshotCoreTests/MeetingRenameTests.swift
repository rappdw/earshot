import Foundation
import Testing
import EarshotCore

struct MeetingRenameTests {
    private let original = """
    {"title": "Weekly sync", "profile": "p", "mode": "in-person", "custom": 1, "started_at": "2026-11-28T09:00:00Z"}
    """

    private func withMeeting(record: String? = nil, _ body: (MeetingFolder, URL) throws -> Void) throws {
        try LibraryFixtures.withDirectory { dir in
            let url = try LibraryFixtures.meeting(
                "2026-11-28_0900_weekly-sync", in: dir, record: Data((record ?? original).utf8),
                files: ["transcript.json": Data(#"{"segments": []}"#.utf8),
                        "transcript.md": Data("# Transcript - Weekly sync\r\n".utf8)])
            try body(MeetingFolder(url: url), dir)
        }
    }

    private func keys(_ folder: MeetingFolder) throws -> [String] {
        let text = try String(contentsOf: folder.fileURL("meeting.json"), encoding: .utf8)
        var found: [(Int, String)] = []
        for key in ["title", "profile", "mode", "custom", "started_at"] {
            if let range = text.range(of: "\"\(key)\"") { found.append((text.distance(from: text.startIndex, to: range.lowerBound), key)) }
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    @Test func renameRewritesOnlyTitle() throws {
        try withMeeting { folder, dir in
            let transcriptJSON = try Data(contentsOf: folder.fileURL("transcript.json"))
            let transcriptMD = try Data(contentsOf: folder.fileURL("transcript.md"))
            let before = try keys(folder)
            let stored = try MeetingRename.rename(folder, to: "Budget review")
            #expect(stored == "Budget review")
            #expect(try keys(folder) == before)
            let record = try #require(try folder.readRecord())
            #expect(record.title == "Budget review")
            let text = try String(contentsOf: folder.fileURL("meeting.json"), encoding: .utf8)
            #expect(text.contains("\"custom\""))
            #expect(text.contains("2026-11-28T09:00:00Z"))
            #expect(folder.name == "2026-11-28_0900_weekly-sync")
            #expect(TestEnv.contents(dir) == ["2026-11-28_0900_weekly-sync"])
            #expect(try Data(contentsOf: folder.fileURL("transcript.json")) == transcriptJSON)
            #expect(try Data(contentsOf: folder.fileURL("transcript.md")) == transcriptMD)
        }
    }

    @Test func titleIsCleanedAndStripped() throws {
        try withMeeting { folder, _ in
            #expect(MeetingRename.validated("  New\u{0007} title \t") == "New title")
            let stored = try MeetingRename.rename(folder, to: "  New\u{0007} title \t")
            #expect(stored == "New title")
            #expect(try folder.readRecord()?.title == "New title")
        }
    }

    @Test(arguments: ["", "   ", "\u{0001}\u{0002}", " \t\u{0007} "])
    func emptyTitleIsRefused(raw: String) throws {
        #expect(MeetingRename.validated(raw) == nil)
        try withMeeting { folder, _ in
            let before = try Data(contentsOf: folder.fileURL("meeting.json"))
            #expect(throws: MeetingEditError.emptyTitle) { try MeetingRename.rename(folder, to: raw) }
            #expect(try Data(contentsOf: folder.fileURL("meeting.json")) == before)
        }
    }

    @Test func unfinishedRecordingIsRefused() throws {
        try withMeeting { folder, _ in
            try Data().write(to: folder.fileURL(RecordingFinisher.markerFileName))
            #expect(throws: MeetingEditError.stillRecording) { try MeetingRename.rename(folder, to: "New") }
        }
    }

    @Test func missingFolderIsNotFound() throws {
        try LibraryFixtures.withDirectory { dir in
            let folder = MeetingFolder(url: dir.appendingPathComponent("gone"))
            #expect(throws: MeetingEditError.notFound) { try MeetingRename.rename(folder, to: "New") }
        }
    }

    @Test func missingOrUnreadableRecordIsRefused() throws {
        try withMeeting { folder, _ in
            try FileManager.default.removeItem(at: folder.fileURL("meeting.json"))
            #expect(throws: MeetingEditError.noRecord) { try MeetingRename.rename(folder, to: "New") }
            try Data("not json".utf8).write(to: folder.fileURL("meeting.json"))
            #expect(throws: MeetingEditError.noRecord) { try MeetingRename.rename(folder, to: "New") }
        }
    }

    @Test func messagesAreExact() {
        let expected: [MeetingEditError: String] = [
            .stillRecording: "This recording is still being saved. Try again when it is finished.",
            .notFound: "This meeting is no longer on this iPhone.",
            .noRecord: "This meeting's details could not be read, so it cannot be renamed.",
            .emptyTitle: "Enter a title.",
            .couldNotSave: "SoundMargin could not save the new title.",
            .couldNotDelete: "SoundMargin could not delete the meeting.",
        ]
        #expect(MeetingEditError.allCases.count == expected.count)
        for error in MeetingEditError.allCases { #expect(error.message == expected[error]) }
    }
}
