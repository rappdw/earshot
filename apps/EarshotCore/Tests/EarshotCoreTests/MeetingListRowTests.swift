import Foundation
import Testing
import EarshotCore

struct MeetingListRowTests {
    private typealias F = LibraryFixtures

    private func scan(_ dir: URL) throws -> LibraryScan {
        try MeetingLibrary(roots: [MeetingsRoot(url: dir)], timeZone: SummaryHarness.utc).scan()
    }

    private func record(_ title: String?, _ started: String, duration: Double?) -> Data {
        F.record(title: title, startedAt: started, endedAt: "2026-11-28T12:00:00Z", durationSec: duration)
    }

    @Test func rowsAreNewestFirstWithTitleDateAndDuration() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_a", in: dir, record: record("Nine", "2026-11-28T09:00:00Z", duration: 61))
            try F.meeting("2026-11-28_110000_b", in: dir, record: record("Eleven", "2026-11-28T11:00:00Z", duration: 3725))
            try F.meeting("2026-11-28_100000_c", in: dir, record: record("Ten", "2026-11-28T10:00:00Z", duration: nil))
            let rows = MeetingListRow.rows(from: try scan(dir), recordingFolder: nil)
            #expect(rows.map(\.title) == ["Eleven", "Ten", "Nine"])
            #expect(rows.map(\.startedAt) == [MeetingTime.parse("2026-11-28T11:00:00Z"),
                                              MeetingTime.parse("2026-11-28T10:00:00Z"),
                                              MeetingTime.parse("2026-11-28T09:00:00Z")])
            #expect(rows.map(\.durationText) == ["1:02:05", "", "1:01"])
            #expect(rows.map(\.folderName) == ["2026-11-28_110000_b", "2026-11-28_100000_c", "2026-11-28_090000_a"])
        }
    }

    @Test func titleFallsBackToFolderName() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_a", in: dir, record: record(nil, "2026-11-28T09:00:00Z", duration: 5))
            try F.meeting("2026-11-28_100000_b", in: dir, record: record("   ", "2026-11-28T10:00:00Z", duration: 5))
            try F.meeting("2026-11-28_110000_c", in: dir, record: Data("not json".utf8))
            let rows = MeetingListRow.rows(from: try scan(dir), recordingFolder: nil)
            #expect(rows.map(\.title) == ["2026-11-28_110000_c", "2026-11-28_100000_b", "2026-11-28_090000_a"])
        }
    }

    @Test func recorderStateOfEachRow() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_idle", in: dir, record: record("Idle", "2026-11-28T09:00:00Z", duration: 5))
            try F.meeting("2026-11-28_100000_saving", in: dir, record: record("Saving", "2026-11-28T10:00:00Z", duration: 5),
                          files: [RecordingFinisher.markerFileName: Data()])
            try F.meeting("2026-11-28_110000_live", in: dir, record: record("Live", "2026-11-28T11:00:00Z", duration: 5))
            let rows = MeetingListRow.rows(from: try scan(dir), recordingFolder: "2026-11-28_110000_live")
            #expect(rows.map(\.recorderState) == [.recording, .saving, .none])
            #expect(rows.map(\.statusText) == ["Recording", "Saving", ""])
            #expect(rows.map(\.canEdit) == [false, false, true])
        }
    }

    @Test func recordingFolderWinsOverMarker() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_live", in: dir, record: record("Live", "2026-11-28T09:00:00Z", duration: 5),
                          files: [RecordingFinisher.markerFileName: Data()])
            let rows = MeetingListRow.rows(from: try scan(dir), recordingFolder: "2026-11-28_090000_live")
            #expect(rows.map(\.recorderState) == [.recording])
        }
    }

    @Test func transcriptAndNotesFlags() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-28_090000_a", in: dir, record: record("A", "2026-11-28T09:00:00Z", duration: 5))
            try F.meeting("2026-11-28_100000_b", in: dir, record: record("B", "2026-11-28T10:00:00Z", duration: 5),
                          files: ["transcript.json": Data("{}".utf8)])
            try F.meeting("2026-11-28_110000_c", in: dir, record: record("C", "2026-11-28T11:00:00Z", duration: 5),
                          files: ["transcript.json": Data("{}".utf8), "notes.md": Data("n".utf8)])
            let found = try scan(dir)
            let rows = MeetingListRow.rows(from: found, recordingFolder: nil)
            #expect(rows.map(\.hasTranscript) == [true, true, false])
            #expect(rows.map(\.hasNotes) == [true, false, false])
            #expect(rows.map(\.id) == found.entries.map(\.id))
        }
    }
}
