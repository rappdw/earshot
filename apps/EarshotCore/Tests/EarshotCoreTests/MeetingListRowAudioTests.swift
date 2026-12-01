import Foundation
import Testing
import EarshotCore

struct MeetingListRowAudioTests {
    private func rows(_ w: ShareWorld) throws -> [MeetingListRow] {
        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: w.root)], timeZone: SummaryHarness.utc).scan()
        return MeetingListRow.rows(from: scan, recordingFolder: nil)
    }

    @Test func transcribedWithoutAudioShowsAudioRemoved() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        try w.meeting(files: ["meeting.json": ShareWorld.record(),
                              "transcript.json": LibraryFixtures.transcriptJSON(segments: [])])
        #expect(try rows(w).map(\.audioRemoved) == [true])
        #expect(MeetingListRow.audioRemovedText == "Audio removed")
    }

    @Test func audioPresentIsNotRemoved() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        try w.meeting(files: ShareWorld.fullFiles())
        #expect(try rows(w).map(\.audioRemoved) == [false])
    }

    @Test func untranscribedWithoutAudioIsNotRemoved() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        try w.meeting(files: ["meeting.json": ShareWorld.record()])
        #expect(try rows(w).map(\.audioRemoved) == [false])
    }

    @Test func unfinishedRecordingIsNotRemoved() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        try w.meeting(files: ["meeting.json": ShareWorld.record(),
                              "transcript.json": LibraryFixtures.transcriptJSON(segments: []),
                              RecordingFinisher.markerFileName: Data()])
        #expect(try rows(w).map(\.audioRemoved) == [false])
    }

    @Test func monitorAudioAloneDoesNotCount() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        try w.meeting(files: ["meeting.json": ShareWorld.record(),
                              "transcript.json": LibraryFixtures.transcriptJSON(segments: []),
                              "monitor_stereo.wav": Data(count: 10)])
        #expect(try rows(w).map(\.audioRemoved) == [true])
    }
}
