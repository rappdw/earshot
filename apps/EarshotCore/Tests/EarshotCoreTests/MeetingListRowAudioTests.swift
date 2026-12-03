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

    @Test func rowsCarryAudioAndJobFacts() throws {
        let w = try ShareWorld()
        defer { w.remove() }
        var withJob = ShareWorld.fullFiles()
        withJob[".earmark.json"] = Data("{}".utf8)
        try w.meeting("2026-11-28_090000_job", files: withJob)
        try w.meeting("2026-11-28_080000_plain", files: ShareWorld.fullFiles())
        try w.meeting("2026-11-28_070000_none", files: ["meeting.json": ShareWorld.record(),
                                                         "transcript.json": LibraryFixtures.transcriptJSON(segments: []),
                                                         "monitor_stereo.wav": Data(count: 10)])
        let rows = Dictionary(uniqueKeysWithValues: try rows(w).map { ($0.folderName, $0) })
        #expect(rows["2026-11-28_090000_job"]?.hasAudio == true)
        #expect(rows["2026-11-28_090000_job"]?.hasTranscriptionJob == true)
        #expect(rows["2026-11-28_080000_plain"]?.hasAudio == true)
        #expect(rows["2026-11-28_080000_plain"]?.hasTranscriptionJob == false)
        #expect(rows["2026-11-28_070000_none"]?.hasAudio == false)
        #expect(rows["2026-11-28_070000_none"]?.hasTranscriptionJob == false)
    }
}
