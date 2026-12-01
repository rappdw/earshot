import Foundation
import Testing
import EarshotCore

struct NotesReadTests {
    private func withFolder(_ body: (MeetingFolder) throws -> Void) throws {
        try LibraryFixtures.withDirectory { dir in
            try body(MeetingFolder(url: dir))
        }
    }

    @Test func notesAreReadVerbatim() throws {
        try withFolder { folder in
            let text = "## Summary\r\nSee [doc](https://e.invalid/x) and <a href=\"https://e.invalid/y\">y</a>\r\n"
            try Data(text.utf8).write(to: folder.fileURL("notes.md"))
            let read = try folder.readNotes()
            #expect(read == text)
            #expect(Data(try #require(read).utf8) == Data(text.utf8))
        }
    }

    @Test func absentNotesAreNil() throws {
        try withFolder { folder in
            #expect(try folder.readNotes() == nil)
            // A directory is not a file.
            try FileManager.default.createDirectory(at: folder.fileURL("notes.md"), withIntermediateDirectories: true)
            #expect(try folder.readNotes() == nil)
        }
    }

    @Test func invalidUTF8IsUnreadable() throws {
        try withFolder { folder in
            try Data([0x68, 0xFF, 0x69]).write(to: folder.fileURL("notes.md"))
            #expect(throws: MeetingFolderError.unreadable(file: "notes.md", reason: "it is not valid UTF-8")) {
                try folder.readNotes()
            }
        }
    }
}
