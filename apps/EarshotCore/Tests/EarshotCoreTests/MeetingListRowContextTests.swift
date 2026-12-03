import Foundation
import Testing
import EarshotCore

struct MeetingListRowContextTests {
    private typealias F = LibraryFixtures

    private func record(_ extra: String) -> Data {
        Data("{\"title\": \"T\", \"mode\": \"in-person\", \"started_at\": \"2026-11-28T09:00:00Z\"\(extra)}".utf8)
    }

    private func rows(_ dir: URL, roots: [MeetingsRoot]? = nil) throws -> [MeetingListRow] {
        let scan = try MeetingLibrary(roots: roots ?? [MeetingsRoot(url: dir)], timeZone: SummaryHarness.utc).scan()
        return MeetingListRow.rows(from: scan, recordingFolder: nil)
    }

    @Test func rowShowsRecordContext() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_a", in: dir, record: record(", \"context\": \"personal\""))
            let row = try #require(try rows(dir).first)
            #expect(row.context == .personal)
            #expect(row.contextText == "Personal")
        }
    }

    @Test func oldMeetingHasNoContext() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_a", in: dir, record: record(""))
            let scan = try MeetingLibrary(roots: [MeetingsRoot(url: dir)], timeZone: SummaryHarness.utc).scan()
            #expect(scan.entries.first?.recordContext == nil)
            let row = try #require(MeetingListRow.rows(from: scan, recordingFolder: nil).first)
            #expect(row.context == nil)
            #expect(row.contextText == "")
            #expect(row.title == "T")
            #expect(row.folderName == "2026-11-28_090000_a")
        }
    }

    @Test func folderContextWins() throws {
        try F.withDirectory { dir in
            let business = dir.appendingPathComponent("business", isDirectory: true)
            try F.meeting("2026-11-28_090000_a", in: business, record: record(", \"context\": \"personal\""))
            let row = try #require(try rows(dir).first)
            #expect(row.contextText == "Business")
        }
    }
}
