import Foundation
import Testing
import EarshotCore

struct MacLibraryRowTests {
    private typealias F = LibraryFixtures

    private func row(hasTranscript: Bool = true, hasNotes: Bool = false) -> MacLibraryRow {
        MacLibraryRow(id: "business/x", folderName: "x", title: "X", context: .business, startedAt: nil,
                      durationText: "", hasTranscript: hasTranscript, hasNotes: hasNotes)
    }

    private let failedTranscription = TranscriptionStatus.failed(.unreadableAudio)
    private let failedSummary = SummaryStatus.failed(.unexpected)

    // MARK: Rows from a scan

    @Test func rowsFollowScanOrderWithinSection() throws {
        try F.withDirectory { dir in
            let business = dir.appendingPathComponent("business", isDirectory: true)
            try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
            try MacLibraryFixtures.cliCallMeeting(in: business, name: "2026-11-01_090000_old", title: "Old")
            try MacLibraryFixtures.cliCallMeeting(in: business, name: "2026-11-03_090000_new", title: "New")
            try MacLibraryFixtures.cliCallMeeting(in: dir, name: "2026-11-02_090000_root", title: "Root")
            let scan = try library(dir).scan()
            let rows = MacLibraryRow.rows(from: scan, section: .business)
            #expect(rows.map(\.title) == ["New", "Old"])
            #expect(rows.map(\.id) == ["business/2026-11-03_090000_new", "business/2026-11-01_090000_old"])
            #expect(rows.allSatisfy { $0.context == .business })
            #expect(MacLibraryRow.rows(from: scan, section: .all).map(\.title) == ["New", "Root", "Old"])
            #expect(MacLibraryRow.rows(from: scan, section: .other).map(\.id) == ["2026-11-02_090000_root"])
        }
    }

    @Test func titleFallsBackToFolderName() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-02_090000_nameless", in: dir,
                          record: F.record(title: nil, startedAt: "2026-11-02T09:00:00Z", endedAt: nil, durationSec: nil),
                          files: ["transcript.json": F.transcriptJSON(segments: [])])
            let rows = MacLibraryRow.rows(from: try library(dir).scan(), section: .all)
            #expect(rows.map(\.title) == ["2026-11-02_090000_nameless"])
            #expect(rows.first?.durationText == "")
        }
    }

    @Test func cliWavMeetingShowsDurationFromHeader() throws {
        try F.withDirectory { dir in
            try MacLibraryFixtures.cliCallMeeting(in: dir)
            let rows = MacLibraryRow.rows(from: try library(dir).scan(), section: .all)
            #expect(rows.count == 1)
            #expect(rows.first?.durationText == "1:30")
            #expect(rows.first?.hasTranscript == true)
            #expect(rows.first?.hasNotes == true)
        }
    }

    @Test func cliMeetingWithoutMeetingJSONUsesFolderName() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-02_090000_bare", in: dir, files: ["far_remote.wav": F.wav(byteRate: 1000, dataBytes: 30_000)])
            let rows = MacLibraryRow.rows(from: try library(dir).scan(), section: .all)
            #expect(rows.map(\.title) == ["2026-11-02_090000_bare"])
            #expect(rows.first?.durationText == "0:30")
            #expect(rows.first?.hasTranscript == false)
            #expect(rows.first?.statusText(transcription: nil, summary: .none) == "Not transcribed")
        }
    }

    // MARK: Status line

    @Test func activeTranscriptionWins() {
        let r = row(hasTranscript: false, hasNotes: true)
        #expect(r.statusText(transcription: .transcribing, summary: .summarizing) == "Transcribing")
        #expect(r.statusText(transcription: .uploading(percent: 40), summary: .none) == "Uploading 40%")
        #expect(r.statusText(transcription: .waiting, summary: .none) == "Waiting")
        #expect(!r.statusIsFailure(transcription: .transcribing, summary: .summarizing))
    }

    @Test func doneTranscriptionFallsThrough() {
        let r = row()
        #expect(r.statusText(transcription: .done, summary: .summarizing) == "Summarizing")
        #expect(r.statusText(transcription: .notNeeded, summary: .summarizing) == "Summarizing")
        #expect(row(hasNotes: true).statusText(transcription: .done, summary: .none) == "Summarized")
    }

    @Test func summaryStatusWhenNoTranscription() {
        let r = row(hasNotes: true)
        #expect(r.statusText(transcription: nil, summary: .sending) == "Sending for a summary")
        #expect(r.statusText(transcription: nil, summary: .queued) == "Summary waiting")
        #expect(r.statusText(transcription: nil, summary: .summarizing) == "Summarizing")
        #expect(r.statusText(transcription: nil, summary: failedSummary) == "Summary failed: Something went wrong.")
    }

    @Test func notTranscribedWithoutTranscript() {
        let r = row(hasTranscript: false, hasNotes: true)
        #expect(r.statusText(transcription: nil, summary: .none) == MacLibraryRow.notTranscribedText)
        #expect(MacLibraryRow.notTranscribedText == "Not transcribed")
    }

    @Test func summarizedWithNotes() {
        #expect(row(hasNotes: true).statusText(transcription: nil, summary: .none) == "Summarized")
    }

    @Test func emptyOtherwise() {
        #expect(row().statusText(transcription: nil, summary: .none) == "")
        #expect(row().statusText(transcription: .done, summary: .none) == "")
    }

    @Test func failureFlagFollowsTheChosenStatus() {
        let r = row(hasTranscript: false)
        #expect(r.statusIsFailure(transcription: failedTranscription, summary: .none))
        #expect(r.statusIsFailure(transcription: failedTranscription, summary: failedSummary))
        // A working transcription hides a failed summary line: the line shown is not a failure.
        #expect(!r.statusIsFailure(transcription: .transcribing, summary: failedSummary))
        #expect(r.statusIsFailure(transcription: nil, summary: failedSummary))
        #expect(!r.statusIsFailure(transcription: nil, summary: .summarizing))
        #expect(!r.statusIsFailure(transcription: nil, summary: .none))
        #expect(!r.statusIsFailure(transcription: .waitingForEarmark(.unreachable), summary: .none))
    }

    @Test func macWordingForTranscriptionWait() {
        let r = row()
        #expect(r.statusText(transcription: .waitingForEarmark(.unreachable), summary: .none)
                == "Waiting for earmark. SoundMargin tries again every few minutes.")
        #expect(r.statusText(transcription: nil, summary: .waitingForEarmark(.unreachable))
                == "Summary waiting for earmark. SoundMargin tries again every few minutes.")
        #expect(r.statusText(transcription: .failed(.unexpected), summary: .none)
                == "Failed: Something went wrong. Click Retry.")
    }

    @Test func rowsCarryAudioAndJobFacts() throws {
        try F.withDirectory { dir in
            try F.meeting("2026-11-02_090000_job", in: dir,
                          record: F.record(title: "Job", startedAt: "2026-11-02T09:00:00Z", endedAt: nil, durationSec: nil),
                          files: ["transcript.json": F.transcriptJSON(segments: []),
                                  "far_remote.flac": Data(count: 5), ".earmark.json": Data("{}".utf8)])
            try F.meeting("2026-11-01_090000_bare", in: dir,
                          record: F.record(title: "Bare", startedAt: "2026-11-01T09:00:00Z", endedAt: nil, durationSec: nil),
                          files: ["transcript.json": F.transcriptJSON(segments: []),
                                  "monitor_stereo.wav": Data(count: 5)])
            let rows = MacLibraryRow.rows(from: try library(dir).scan(), section: .all)
            let byTitle = Dictionary(uniqueKeysWithValues: rows.map { ($0.title, $0) })
            #expect(byTitle["Job"]?.hasAudio == true)
            #expect(byTitle["Job"]?.hasTranscriptionJob == true)
            #expect(byTitle["Bare"]?.hasAudio == false)
            #expect(byTitle["Bare"]?.hasTranscriptionJob == false)
        }
    }

    @Test func rowOrderIsTheSameOnEveryScan() throws {
        try F.withDirectory { dir in
            let business = dir.appendingPathComponent("business", isDirectory: true)
            let personal = dir.appendingPathComponent("personal", isDirectory: true)
            for url in [business, personal] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            func record(_ title: String, _ started: String?) -> Data {
                F.record(title: title, startedAt: started, endedAt: nil, durationSec: nil)
            }
            let same = "2026-11-05T09:00:00Z"
            let files = ["transcript.json": F.transcriptJSON(segments: [])]
            try F.meeting("2026-11-05_090000_b", in: business, record: record("B", same), files: files)
            try F.meeting("2026-11-05_090000_p", in: personal, record: record("P", same), files: files)
            try F.meeting("2026-11-05_090000_same", in: business, record: record("S1", same), files: files)
            try F.meeting("2026-11-05_090000_same", in: personal, record: record("S2", same), files: files)
            try F.meeting("2026-11-04_090000_r", in: dir, record: record("R", "2026-11-04T09:00:00Z"), files: files)
            try F.meeting("notes-only", in: dir, record: record("N", nil), files: files)
            let lib = library(dir)
            let first = MacLibraryRow.rows(from: try lib.scan(), section: .all).map(\.id)
            let second = MacLibraryRow.rows(from: try lib.scan(), section: .all).map(\.id)
            #expect(first == second)
            #expect(first == [
                "business/2026-11-05_090000_same", "personal/2026-11-05_090000_same",
                "personal/2026-11-05_090000_p", "business/2026-11-05_090000_b",
                "2026-11-04_090000_r", "notes-only",
            ])
        }
    }
}
