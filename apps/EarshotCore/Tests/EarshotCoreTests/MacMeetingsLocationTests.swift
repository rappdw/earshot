import Foundation
import Testing
import EarshotCore

struct MacMeetingsLocationTests {
    private typealias F = LibraryFixtures

    @Test func keyForEachContext() throws {
        try F.withDirectory { dir in
            let business = dir.appendingPathComponent("business", isDirectory: true)
            let personal = dir.appendingPathComponent("personal", isDirectory: true)
            for parent in [business, personal] { try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true) }
            try MacLibraryFixtures.cliCallMeeting(in: business, name: "2026-11-20_140000_b")
            try MacLibraryFixtures.cliCallMeeting(in: personal, name: "2026-11-20_140000_p")
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: "2026-11-20_140000_r")
            let scan = try library(dir).scan()
            let keys = scan.entries.map { MacMeetingsLocation.key(for: $0) }.sorted()
            #expect(keys == ["2026-11-20_140000_r", "business/2026-11-20_140000_b", "personal/2026-11-20_140000_p"])
            #expect(MacMeetingsLocation.key(folderName: "x", context: .business) == "business/x")
            #expect(MacMeetingsLocation.key(folderName: "x", context: .personal) == "personal/x")
            #expect(MacMeetingsLocation.key(folderName: "x", context: nil) == "x")
        }
    }

    @Test func parseAcceptsContextAndRootKeys() {
        let business = MacMeetingsLocation.parse("business/2026-11-28_090000_x")
        #expect(business?.context == .business)
        #expect(business?.name == "2026-11-28_090000_x")
        let personal = MacMeetingsLocation.parse("personal/a b")
        #expect(personal?.context == .personal)
        #expect(personal?.name == "a b")
        let root = MacMeetingsLocation.parse("2026-11-28_090000_x")
        #expect(root != nil)
        #expect(root?.context == nil)
        #expect(root?.name == "2026-11-28_090000_x")
    }

    @Test func parseRefusesHiddenSlashNulEmpty() {
        let refused = ["", "business/", "personal/", ".x", "business/.x", "personal/..", "..", "a/b", "business/a/b",
                       "x\u{0}y", "business/x\u{0}", "\u{0}", "/x", "x/"]
        for key in refused {
            #expect(MacMeetingsLocation.parse(key) == nil, "refused key")
        }
    }

    @Test func parseRefusesContextNamesAtTopLevel() {
        #expect(MacMeetingsLocation.parse("business") == nil)
        #expect(MacMeetingsLocation.parse("personal") == nil)
        #expect(MacMeetingsLocation.parse("business/business") != nil)
    }

    @Test func parseRefusesUnknownPrefix() {
        #expect(MacMeetingsLocation.parse("other/x") == nil)
        #expect(MacMeetingsLocation.parse("Business/x") == nil)
        #expect(MacMeetingsLocation.parse("archive/x") == nil)
    }

    @Test func folderNeedsAnExistingDirectory() throws {
        try F.withDirectory { dir in
            let business = dir.appendingPathComponent("business", isDirectory: true)
            try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
            try F.meeting("m1", in: business)
            try F.meeting("m2", in: dir)
            try Data("x".utf8).write(to: dir.appendingPathComponent("afile"))
            #expect(MacMeetingsLocation.folder(key: "business/m1", in: dir)?.url.standardizedFileURL
                    == business.appendingPathComponent("m1").standardizedFileURL)
            #expect(MacMeetingsLocation.folder(key: "m2", in: dir) != nil)
            #expect(MacMeetingsLocation.folder(key: "m1", in: dir) == nil)
            #expect(MacMeetingsLocation.folder(key: "personal/m1", in: dir) == nil)
            #expect(MacMeetingsLocation.folder(key: "afile", in: dir) == nil)
            #expect(MacMeetingsLocation.folder(key: "../m2", in: business) == nil)
            #expect(MacMeetingsLocation.folder(key: "business/..", in: dir) == nil)
        }
    }

    @Test func sweepClearsLeftoversInRootAndContexts() throws {
        try F.withDirectory { dir in
            let fm = FileManager.default
            let places = [dir, dir.appendingPathComponent("business", isDirectory: true),
                          dir.appendingPathComponent("personal", isDirectory: true)]
            for place in places {
                try fm.createDirectory(at: place, withIntermediateDirectories: true)
                try F.meeting(".deleting-ABC", in: place, files: ["a": Data("x".utf8)])
                try F.meeting("keep", in: place)
            }
            MacMeetingsLocation.sweepDeletionLeftovers(in: dir)
            for place in places {
                #expect(!fm.fileExists(atPath: place.appendingPathComponent(".deleting-ABC").path))
                #expect(fm.fileExists(atPath: place.appendingPathComponent("keep").path))
            }
        }
    }

    @Test func sweepLeavesOtherHiddenFolders() throws {
        try F.withDirectory { dir in
            let business = dir.appendingPathComponent("business", isDirectory: true)
            try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
            try F.meeting(".earshot-incoming-x", in: business)
            try F.meeting(".hidden", in: dir)
            MacMeetingsLocation.sweepDeletionLeftovers(in: dir)
            #expect(FileManager.default.fileExists(atPath: business.appendingPathComponent(".earshot-incoming-x").path))
            #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".hidden").path))
        }
    }
}
