import Foundation
import Testing
import EarshotCore

struct MacSearchRowsTests {
    private typealias F = LibraryFixtures

    private func transcript(_ text: String) -> Data { F.transcriptJSON(segments: [("ROOM", 5, text)]) }

    private func record(_ title: String, _ started: String) -> Data {
        F.record(title: title, startedAt: started, endedAt: "2026-11-28T12:00:00Z", durationSec: 60)
    }

    private func rows(_ query: String, _ dir: URL) throws -> [MeetingSearchRow] {
        let results = try MeetingSearchRows.search(query, root: dir, timeZone: MacLibraryFixtures.utc, isCancelled: { false })
        return MeetingSearchRows.rows(from: results)
    }

    private func contexts(_ dir: URL) throws {
        for context in ["business", "personal"] {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(context, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
    }

    @Test func searchFindsMeetingsInEveryContext() throws {
        try F.withDirectory { dir in
            try contexts(dir)
            try F.meeting("m-b", in: dir.appendingPathComponent("business"), record: record("B", "2026-11-28T09:00:00Z"),
                          files: ["transcript.json": transcript("the zebra budget")])
            try F.meeting("m-p", in: dir.appendingPathComponent("personal"), record: record("P", "2026-11-28T10:00:00Z"),
                          files: ["transcript.json": transcript("zebra at home")])
            try F.meeting("m-r", in: dir, record: record("R", "2026-11-28T11:00:00Z"),
                          files: ["transcript.json": transcript("another zebra")])
            try F.meeting("m-none", in: dir, record: record("N", "2026-11-28T12:00:00Z"),
                          files: ["transcript.json": transcript("nothing")])
            let found = try rows("zebra", dir)
            #expect(found.map(\.title) == ["R", "P", "B"])
            #expect(found.map(\.key) == ["m-r", "personal/m-p", "business/m-b"])
        }
    }

    @Test func rowsCarryKeyAndContext() throws {
        try F.withDirectory { dir in
            try contexts(dir)
            try F.meeting("m-b", in: dir.appendingPathComponent("business"), record: record("B", "2026-11-28T09:00:00Z"),
                          files: ["transcript.json": transcript("zebra")])
            try F.meeting("m-r", in: dir, record: record("R", "2026-11-28T11:00:00Z"),
                          files: ["transcript.json": transcript("zebra")])
            let found = try rows("zebra", dir)
            let business = try #require(found.first { $0.folderName == "m-b" })
            #expect(business.key == "business/m-b")
            #expect(business.context == .business)
            #expect(business.id == "m-b")
            let root = try #require(found.first { $0.folderName == "m-r" })
            #expect(root.key == "m-r")
            #expect(root.context == nil)
        }
    }

    @Test func sameFolderNameInTwoContextsGivesTwoKeys() throws {
        try F.withDirectory { dir in
            try contexts(dir)
            for context in ["business", "personal"] {
                try F.meeting("2026-11-28_090000_same", in: dir.appendingPathComponent(context),
                              record: record(context, "2026-11-28T09:00:00Z"),
                              files: ["transcript.json": transcript("zebra")])
            }
            let found = try rows("zebra", dir)
            #expect(Set(found.map(\.key)) == ["business/2026-11-28_090000_same", "personal/2026-11-28_090000_same"])
            #expect(found.count == 2)
        }
    }

    @Test func phoneRowsKeepTheFolderNameAsKey() {
        let row = MeetingSearchRow(folderName: "f", title: "t", startedAt: nil, snippet: "", matchCount: 1,
                                   hasTranscript: true)
        #expect(row.key == "f")
        #expect(row.context == nil)
        #expect(row.id == "f")
    }
}
