import Foundation
import Testing
import EarshotCore

struct MeetingIgnoreMarkerTests {
    private typealias F = LibraryFixtures

    private func files(_ url: URL) -> [String] { TestEnv.contents(url).sorted() }

    @Test func markWritesEmptyMarker() throws {
        try F.withDirectory { dir in
            let url = try F.meeting("2026-11-01_100000_a", in: dir, files: ["notes.md": Data("keep".utf8), "far_remote.flac": F.audio(bytes: 3000)])
            let folder = MeetingFolder(url: url)
            try folder.markIgnored()
            let marker = url.appendingPathComponent(".earshot-ignore")
            #expect(try Data(contentsOf: marker).isEmpty)
            #expect(folder.isIgnored)
            #expect(try Data(contentsOf: url.appendingPathComponent("notes.md")) == Data("keep".utf8))
            #expect(try Data(contentsOf: url.appendingPathComponent("far_remote.flac")) == F.audio(bytes: 3000))
            #expect(files(url) == [".earshot-ignore", "far_remote.flac", "notes.md"])
        }
    }

    @Test func markIsIdempotent() throws {
        try F.withDirectory { dir in
            let folder = MeetingFolder(url: try F.meeting("2026-11-01_100000_a", in: dir))
            try folder.markIgnored()
            try folder.markIgnored()
            #expect(folder.isIgnored)
            #expect(files(folder.url) == [".earshot-ignore"])
        }
    }

    @Test func clearRemovesMarker() throws {
        try F.withDirectory { dir in
            let folder = MeetingFolder(url: try F.meeting("2026-11-01_100000_a", in: dir))
            try folder.markIgnored()
            try folder.clearIgnored()
            #expect(!folder.isIgnored)
            #expect(files(folder.url).isEmpty)
        }
    }

    @Test func clearWithoutMarkerIsNoOp() throws {
        try F.withDirectory { dir in
            let folder = MeetingFolder(url: try F.meeting("2026-11-01_100000_a", in: dir))
            try folder.clearIgnored()
            #expect(!folder.isIgnored)
        }
    }

    @Test func markerFolderDoesNotCount() throws {
        try F.withDirectory { dir in
            let url = try F.meeting("2026-11-01_100000_a", in: dir)
            let marker = url.appendingPathComponent(".earshot-ignore")
            try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
            let folder = MeetingFolder(url: url)
            #expect(!folder.isIgnored)
            try folder.clearIgnored()
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: marker.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        }
    }

    @Test func markMissingFolderThrows() throws {
        try F.withDirectory { dir in
            let folder = MeetingFolder(url: dir.appendingPathComponent("missing"))
            #expect(throws: (any Error).self) { try folder.markIgnored() }
        }
    }

    @Test func markAffectsPendingAndList() throws {
        try F.withDirectory { dir in
            let url = try F.meeting("2026-11-01_100000_a", in: dir,
                                    record: F.record(title: nil, startedAt: "2026-11-01T10:00:00Z", endedAt: "2026-11-01T11:00:00Z", durationSec: 5),
                                    files: ["far_remote.flac": F.audio(bytes: 2048)])
            let lib = library(dir)
            #expect(LibraryPending.select(from: try lib.scan().entries, now: F.now).meetings.count == 1)
            try MeetingFolder(url: url).markIgnored()
            let after = try lib.scan().entries
            let list = LibraryPending.select(from: after, now: F.now)
            #expect(list.meetings.isEmpty)
            #expect(list.hiddenIgnoredCount == 1)
            #expect(after.count == 1 && after[0].isIgnored)
        }
    }
}
