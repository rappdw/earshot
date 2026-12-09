import Foundation
import Testing
import EarshotCore

struct MacTranscribeAgainTextTests {
    @Test func constants() {
        #expect(MacTranscribeAgain.menuTitle == "Transcribe Again\u{2026}")
        #expect(MacTranscribeAgain.buttonTitle == "Transcribe Again")
        #expect(MacTranscribeAgain.offeredText
                == "This transcript was made before SoundMargin transcribed calls from the mix, so some words may appear twice.")
        #expect(MacTranscribeAgain.requestedText
                == "Transcribing again from the mix. The earlier transcript is shown until the new one is ready.")
        #expect(MacTranscribeAgain.earlierSummaryText
                == "This summary was written from the earlier transcript. Click Summarize again to update it.")
    }

    @Test func titleForOneAndSeveral() {
        #expect(MacTranscribeAgain.confirmationTitle(titles: ["Weekly sync"])
                == "Transcribe \u{201C}Weekly sync\u{201D} again?")
        #expect(MacTranscribeAgain.confirmationTitle(titles: ["a", "b", "c"]) == "Transcribe 3 meetings again?")
        #expect(MacTranscribeAgain.confirmationTitle(titles: []) == "Transcribe again?")
    }

    private let oneBase = "SoundMargin sends this call's two recordings to earmark again and makes a new transcript from them mixed together, so words both recordings caught appear once. The current transcript.json and transcript.md are kept in the meeting folder as earlier-transcript copies, and the new transcript replaces them when it is ready. Until then the current transcript is shown. Nothing is deleted. Changes made by hand to the transcript files stay only in the copies."

    private let manyBase = "SoundMargin sends each call's two recordings to earmark again, one call at a time, and makes new transcripts from them mixed together, so words both recordings caught appear once. Each meeting's current transcript.json and transcript.md are kept in its folder as earlier-transcript copies, and the new transcript replaces them when it is ready. Until then the current transcripts are shown. Nothing is deleted. Changes made by hand to the transcript files stay only in the copies."

    @Test func messageForOneWithAndWithoutNotes() {
        #expect(MacTranscribeAgain.confirmationMessage(count: 1, anyNotes: false) == oneBase)
        #expect(MacTranscribeAgain.confirmationMessage(count: 1, anyNotes: true)
                == oneBase + " The summary (notes.md) is kept as it is. It was written from the earlier transcript, so click Summarize again afterwards.")
    }

    @Test func messageForSeveralWithAndWithoutNotes() {
        #expect(MacTranscribeAgain.confirmationMessage(count: 2, anyNotes: false) == manyBase)
        #expect(MacTranscribeAgain.confirmationMessage(count: 5, anyNotes: true)
                == manyBase + " Summaries (notes.md) are kept as they are. They were written from the earlier transcripts, so summarize those meetings again afterwards.")
    }

    @Test func everyErrorHasItsMessage() {
        let expected: [MacTranscribeAgainError: String] = [
            .notFound: "This meeting is no longer in the meetings folder.",
            .stillRecording: "This meeting is still being recorded. Try again when the recording has stopped.",
            .beingDelivered: "SoundMargin is still moving this recording into the meetings folder. Try again in a moment.",
            .alreadyRequested: "This meeting is already waiting to be transcribed again.",
            .noTranscript: "This meeting has no transcript yet. Transcribe it from Pending.",
            .notACall: "Only a call with both of its recordings can be transcribed again.",
            .alreadyFromMix: "This meeting's transcript is already made from the mix.",
            .unreadableTranscript: "This meeting's transcript could not be read, so SoundMargin did not change it.",
            .beingTranscribed: "This meeting is being transcribed. Try again when it is finished.",
            .beingSummarized: "This meeting is being summarized. Try again when it is finished.",
            .couldNotKeep: "SoundMargin could not keep a copy of the transcript, so nothing was changed.",
            .couldNotStart: "SoundMargin could not mark this meeting to be transcribed again. Its transcript was not changed.",
        ]
        #expect(Set(MacTranscribeAgainError.allCases) == Set(expected.keys))
        for error in MacTranscribeAgainError.allCases { #expect(error.message == expected[error]) }
        for text in expected.values { #expect(!text.contains("\u{2014}")) }
    }

    @Test func displayedStatusShowsWaitingForARequest() {
        #expect(MacTranscribeAgain.displayedStatus(nil, isRequested: true) == .waiting)
        #expect(MacTranscribeAgain.displayedStatus(.notNeeded, isRequested: true) == .waiting)
        #expect(MacTranscribeAgain.displayedStatus(.done, isRequested: true) == .waiting)
        #expect(MacTranscribeAgain.displayedStatus(.transcribing, isRequested: true) == .transcribing)
        #expect(MacTranscribeAgain.displayedStatus(.failed(.couldNotSave), isRequested: true) == .failed(.couldNotSave))
        #expect(MacTranscribeAgain.displayedStatus(nil, isRequested: false) == nil)
        #expect(MacTranscribeAgain.displayedStatus(.done, isRequested: false) == .done)
    }

    @Test func reportMessage() {
        #expect(MacTranscribeAgainReport(requested: ["a"]).message == nil)
        let one = MacTranscribeAgainReport(refused: [.init(key: "a", title: "A", error: .notACall)])
        #expect(one.message == MacTranscribeAgainError.notACall.message)
        #expect(one.total == 1)
    }
}
