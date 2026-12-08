import Foundation
import Testing
import EarshotCore

struct MacLibraryRowTranscribeAgainTests {
    private func row(hasTranscript: Bool = true, again: Bool = false, requested: Bool = false,
                     hasAudio: Bool = true) -> MacLibraryRow {
        MacLibraryRow(id: "business/x", folderName: "x", title: "X", context: .business, startedAt: nil,
                      durationText: "", hasTranscript: hasTranscript, hasNotes: false, hasAudio: hasAudio,
                      canTranscribeAgain: again, isTranscribingAgain: requested)
    }

    @Test func rowsCarryTheSurvey() throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let offered = try h.oldCall(title: "Offered")
        let requested = try h.oldCall(title: "Requested")
        try h.requestTranscribeAgain(requested)
        let plain = try h.callMeeting(title: "Plain")
        let scan = try h.scan()
        let survey = MacTranscribeAgainSurvey.make(from: scan)
        let rows = Dictionary(uniqueKeysWithValues: MacLibraryRow.rows(from: scan, section: .all, survey: survey)
            .map { ($0.id, $0) })
        #expect(rows[h.id(offered)]?.canTranscribeAgain == true)
        #expect(rows[h.id(offered)]?.isTranscribingAgain == false)
        #expect(rows[h.id(requested)]?.canTranscribeAgain == false)
        #expect(rows[h.id(requested)]?.isTranscribingAgain == true)
        #expect(rows[h.id(plain)]?.canTranscribeAgain == false)
        // Without a survey nothing is offered.
        let bare = MacLibraryRow.rows(from: scan, section: .all)
        #expect(bare.allSatisfy { !$0.canTranscribeAgain && !$0.isTranscribingAgain })
    }

    @Test func requestedShowsWaitingWithoutAStatus() {
        let waiting = TranscriptionStatus.waiting.text(for: .mac)
        let r = row(requested: true)
        #expect(r.statusText(transcription: nil, summary: .none) == waiting)
        #expect(r.statusText(transcription: .done, summary: .none) == waiting)
        #expect(r.statusText(transcription: .notNeeded, summary: .none) == waiting)
        #expect(!r.statusIsFailure(transcription: nil, summary: .none))
        // Not requested: the old lines.
        #expect(row().statusText(transcription: nil, summary: .none) == "")
    }

    @Test func requestedShowsTheTranscriberStatus() {
        let r = row(requested: true)
        #expect(r.statusText(transcription: .transcribing, summary: .none) == TranscriptionStatus.transcribing.text(for: .mac))
        #expect(r.statusText(transcription: .uploading(percent: nil), summary: .none)
                == TranscriptionStatus.uploading(percent: nil).text(for: .mac))
    }

    @Test func requestedFailureIsAFailureLine() {
        let failed = TranscriptionStatus.failed(.couldNotSave)
        let r = row(requested: true)
        #expect(r.statusText(transcription: failed, summary: .none) == failed.text(for: .mac))
        #expect(r.statusIsFailure(transcription: failed, summary: .none))
    }

    @Test func summarizeDisabledWhileRequested() {
        #expect(row().canSummarize)
        #expect(row(again: true).canSummarize)
        #expect(!row(requested: true).canSummarize)
        #expect(!row(hasTranscript: false).canSummarize)
    }

    @Test func deleteRecordingNotOfferedWhileRequested() {
        #expect(row().offersDeleteRecording(transcriptionInFlight: false))
        #expect(row(again: true).offersDeleteRecording(transcriptionInFlight: false))
        #expect(!row().offersDeleteRecording(transcriptionInFlight: true))
        #expect(!row(requested: true).offersDeleteRecording(transcriptionInFlight: false))
        #expect(!row(hasAudio: false).offersDeleteRecording(transcriptionInFlight: false))
    }
}
