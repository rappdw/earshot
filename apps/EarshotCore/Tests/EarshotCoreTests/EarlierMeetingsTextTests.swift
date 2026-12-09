import Foundation
import Testing
import EarshotCore

struct EarlierMeetingsTextTests {
    @Test func countLine() {
        #expect(EarlierMeetingsText.countLine(1) == "1 meeting in earlier folders")
        #expect(EarlierMeetingsText.countLine(2) == "2 meetings in earlier folders")
        #expect(EarlierMeetingsText.countLine(340) == "340 meetings in earlier folders")
    }

    @Test func promptTexts() {
        #expect(EarlierMeetingsText.buttonTitle == "Move Meetings Here\u{2026}")
        #expect(EarlierMeetingsText.promptTitle(count: 12, context: .business, destinationName: "Work")
                == "Move 12 existing Business meetings to Work?")
        #expect(EarlierMeetingsText.promptTitle(count: 1, context: .personal, destinationName: "Home")
                == "Move 1 existing Personal meeting to Home?")
        #expect(EarlierMeetingsText.promptMessage(context: .business, destinationName: "Work")
                == "They are in folders Business used before. Each meeting folder is moved into Work. "
                + "Meetings not moved stay in the library where they are.")
        #expect(EarlierMeetingsText.moveButton == "Move")
        #expect(EarlierMeetingsText.notNowButton == "Not Now")
        #expect(EarlierMeetingsText.okButton == "OK")
    }

    @Test func progressAndOtherTexts() {
        #expect(EarlierMeetingsText.progress(done: 12, total: 340) == "Moving 12 of 340 meetings\u{2026}")
        #expect(EarlierMeetingsText.nothingToMove(.business) == "There are no meetings in earlier Business folders to move.")
        #expect(EarlierMeetingsText.otherVolumeLine(context: .personal, displayPath: "~/Old")
                == "Earlier Personal folder ~/Old is on another disk, so SoundMargin cannot move its meetings. Move them in Finder.")
        #expect(EarlierMeetingsText.stoppedForImport
                == "SoundMargin started importing a meeting, so the rest were not moved. "
                + "Choose Move Meetings Here\u{2026} again when the import is finished.")
        #expect(EarlierMeetingsText.stoppedCancelled == "The rest were not moved.")
        #expect(EarlierMeetingsText.couldNotRead == "SoundMargin could not read the earlier folders. Nothing was changed.")
    }

    @Test func textsHaveNoEmDash() {
        let all = [EarlierMeetingsText.countLine(3), EarlierMeetingsText.buttonTitle,
                   EarlierMeetingsText.promptTitle(count: 2, context: .business, destinationName: "W"),
                   EarlierMeetingsText.promptMessage(context: .business, destinationName: "W"),
                   EarlierMeetingsText.progress(done: 1, total: 2), EarlierMeetingsText.nothingToMove(.personal),
                   EarlierMeetingsText.otherVolumeLine(context: .business, displayPath: "~/x"),
                   EarlierMeetingsText.stoppedForImport, EarlierMeetingsText.stoppedCancelled,
                   EarlierMeetingsText.couldNotRead]
        for text in all { #expect(!text.contains("\u{2014}")) }
    }

    private func moved(_ key: String, recordUpdated: Bool = true) -> MacMeetingMoved {
        MacMeetingMoved(oldKey: "business/\(key)", newKey: "business@x/\(key)", recordUpdated: recordUpdated)
    }

    @Test func reportMessageForms() {
        // All moved.
        let all = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 2,
                                        moved: [moved("a"), moved("b")])
        #expect(all.message == "Moved 2 of 2 meetings to Work.")
        #expect(all.movedCount == 2)
        // One meeting is still the same form.
        let one = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 1, moved: [moved("a")])
        #expect(one.message == "Moved 1 of 1 meetings to Work.")
        // Alread-there counts as moved.
        let there = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 2,
                                          moved: [moved("a")], unchanged: ["business/b"])
        #expect(there.message == "Moved 2 of 2 meetings to Work.")
        // Some refused, one stale record, one other-volume folder, a stop.
        let report = EarlierMeetingsReport(
            context: .business, destinationName: "Work", total: 9,
            moved: [moved("a"), moved("b", recordUpdated: false)],
            refused: [MacMeetingMoveRefusal(key: "business/c", title: "Q3 \u{201C}plan\u{201D} \u{1F4C8}", error: .nameTaken),
                      MacMeetingMoveRefusal(key: "business/d", title: "d", error: .beingSummarized)],
            otherVolumeFolders: ["~/Old"], stop: .importing, movedTitles: ["business/b": "Budget"])
        #expect(report.message == [
            "Moved 2 of 9 meetings to Work.",
            "\u{201C}Q3 \u{201C}plan\u{201D} \u{1F4C8}\u{201D}: A folder with the same name is already there. Neither folder was changed.",
            "\u{201C}d\u{201D}: This meeting is being summarized. Try again when it is finished.",
            "\u{201C}Budget\u{201D}: moved, but its meeting.json still names the old context.",
            "Earlier Business folder ~/Old is on another disk, so SoundMargin cannot move its meetings. Move them in Finder.",
            EarlierMeetingsText.stoppedForImport,
        ].joined(separator: "\n"))
        let cancelled = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 3,
                                              moved: [moved("a")], stop: .cancelled)
        #expect(cancelled.message == "Moved 1 of 3 meetings to Work.\nThe rest were not moved.")
        // A stale record with no title known falls back to the key.
        let stale = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 1,
                                          moved: [moved("a", recordUpdated: false)])
        #expect(stale.message == "Moved 1 of 1 meetings to Work.\n\u{201C}business/a\u{201D}: moved, but its meeting.json still names the old context.")
    }

    @Test func reportMessageForNothingAndForWholeRefusals() {
        let empty = EarlierMeetingsReport(context: .personal, destinationName: "Home", total: 0)
        #expect(empty.message == "There are no meetings in earlier Personal folders to move.")
        for error in [MacMeetingMoveError.destinationUnavailable, .beingImported] {
            let whole = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 5, refusedWhole: error)
            #expect(whole.message == error.message)
            #expect(whole.movedCount == 0)
        }
    }

    @Test func followingSelectionMapsMovedKeys() {
        let report = EarlierMeetingsReport(context: .business, destinationName: "Work", total: 2,
                                           moved: [moved("a")])
        #expect(report.followingSelection(["business/a", "business/b", "personal/z"])
                == ["business@x/a", "business/b", "personal/z"])
        #expect(report.followingSelection(["business/b"]) == ["business/b"])
        #expect(report.followingSelection([]).isEmpty)
    }
}
