import Foundation
import Testing
import EarshotCore

struct PhoneFolderLookupTests {
    @Test(arguments: ["", ".", "..", ".hidden", "a/b", "../x", "x\u{0}y", "missing", "plain-file", ".earmark-deletions.json"])
    func onlyPlainChildFoldersAreFound(name: String) throws {
        try LibraryFixtures.withDirectory { dir in
            let root = dir.appendingPathComponent("Meetings", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: root.appendingPathComponent("plain-file"))
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("x"), withIntermediateDirectories: true)
            #expect(PhoneMeetingsLocation.folder(named: name, in: root) == nil)
        }
    }

    @Test func existingFolderIsFound() throws {
        try LibraryFixtures.withDirectory { dir in
            let url = dir.appendingPathComponent("2026-11-28_090000_weekly", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let found = PhoneMeetingsLocation.folder(named: "2026-11-28_090000_weekly", in: dir)
            #expect(found?.url.standardizedFileURL == url.standardizedFileURL)
            #expect(found?.name == "2026-11-28_090000_weekly")
        }
    }

    @Test func deletionQueueLivesInTheRoot() {
        let root = URL(fileURLWithPath: "/tmp/Meetings", isDirectory: true)
        #expect(PhoneMeetingsLocation.deletionQueueFileName == ".earmark-deletions.json")
        #expect(PhoneMeetingsLocation.deletionQueue(root: root).path == "/tmp/Meetings/.earmark-deletions.json")
    }
}
