import Foundation
import Testing
import EarshotCore

struct MeetingMoveMenuTests {
    private func enabled(_ keys: [String]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: MeetingMoveMenu.choices(forKeys: keys).map { ($0.id, $0.isEnabled) })
    }

    @Test func choicesInOrderWithTitles() {
        let choices = MeetingMoveMenu.choices(forKeys: ["2026-01-01_000000_a"])
        #expect(choices.map(\.id) == ["business", "personal", "root"])
        #expect(choices.map(\.title) == ["Business", "Personal", "Other"])
        #expect(choices.map(\.destination) == [.context(.business), .context(.personal), .meetingsFolder])
        #expect(MeetingMoveMenu.title == "Move to")
    }

    @Test func currentContextDisabled() {
        #expect(enabled(["business/2026-01-01_000000_a"]) == ["business": false, "personal": true, "root": true])
        #expect(enabled(["personal/2026-01-01_000000_a"]) == ["business": true, "personal": false, "root": true])
        #expect(enabled(["2026-01-01_000000_a"]) == ["business": true, "personal": true, "root": false])
    }

    @Test func mixedSelectionEnablesAll() {
        #expect(enabled(["business/a", "personal/b"]) == ["business": true, "personal": true, "root": true])
        #expect(enabled(["business/a", "b"]) == ["business": true, "personal": true, "root": true])
    }

    @Test func allInOneContextDisablesIt() {
        #expect(enabled(["business/a", "business/b"]) == ["business": false, "personal": true, "root": true])
    }

    @Test func noParseableKeyDisablesAll() {
        #expect(enabled([]) == ["business": false, "personal": false, "root": false])
        #expect(enabled(["../x", "business"]) == ["business": false, "personal": false, "root": false])
        // An unparseable key is ignored beside a parseable one.
        #expect(enabled(["../x", "business/a"]) == ["business": false, "personal": true, "root": true])
    }

    @Test func selectionText() {
        #expect(MeetingMoveMenu.selectionText(count: 2) == "2 meetings selected.")
        #expect(MeetingMoveMenu.selectionText(count: 11) == "11 meetings selected.")
    }

    @Test func messagesAreExact() {
        let expected: [MacMeetingMoveError: String] = [
            .notFound: "This meeting is no longer in the meetings folder.",
            .alreadyThere: "This meeting is already there.",
            .stillRecording: "This meeting is still being recorded. Try again when the recording has stopped.",
            .beingDelivered: "SoundMargin is still moving this recording into the meetings folder. Try again in a moment.",
            .reservedName: "A meeting folder named business or personal cannot go directly in the meetings folder.",
            .nameTaken: "A folder with the same name is already there. Neither folder was changed.",
            .beingTranscribed: "This meeting is being transcribed. Try again when it is finished.",
            .beingSummarized: "This meeting is being summarized. Try again when it is finished.",
            .otherVolume: "That folder is on another disk, so SoundMargin cannot move the meeting there safely. Nothing was changed.",
            .couldNotMove: "SoundMargin could not move the meeting. Nothing was changed.",
            .beingImported: "SoundMargin is importing a meeting. Try again when the import is finished.",
            .beingChanged: "This meeting is being changed. Try again in a moment.",
            .destinationUnavailable: "The folder for that context cannot be found. Reconnect its disk, or choose the folder again in SoundMargin's Settings. Nothing was changed.",
        ]
        #expect(Set(MacMeetingMoveError.allCases) == Set(expected.keys))
        for (error, text) in expected { #expect(error.message == text) }
        for error in MacMeetingMoveError.allCases { #expect(!error.message.contains("\u{2014}")) }
    }

    @Test func destinationTitles() {
        #expect(MeetingMoveMenu.title(for: .context(.business)) == "Business")
        #expect(MeetingMoveMenu.title(for: .context(.personal)) == "Personal")
        #expect(MeetingMoveMenu.title(for: .meetingsFolder) == "Other")
    }

    @Test func followingSelectionMapsMovedKeys() {
        let report = MacMeetingMoveReport(
            destination: .context(.business),
            moved: [MacMeetingMoved(oldKey: "a", newKey: "business/a", recordUpdated: true),
                    MacMeetingMoved(oldKey: "personal/b", newKey: "business/b", recordUpdated: true)],
            unchanged: ["business/c"],
            refused: [MacMeetingMoveRefusal(key: "d", title: "D", error: .nameTaken)])
        #expect(report.followingSelection(["a", "personal/b", "business/c", "d", "e"])
                == ["business/a", "business/b", "business/c", "d", "e"])
        #expect(report.followingSelection([]).isEmpty)
        #expect(report.total == 4)
    }

    @Test func messageIsNilWithoutRefusalsOrWarnings() {
        let report = MacMeetingMoveReport(
            destination: .meetingsFolder,
            moved: [MacMeetingMoved(oldKey: "business/a", newKey: "a", recordUpdated: true)],
            unchanged: ["b"])
        #expect(report.message == nil)
    }

    @Test func messageForOneRefusalIsTheReason() {
        let report = MacMeetingMoveReport(
            destination: .meetingsFolder,
            refused: [MacMeetingMoveRefusal(key: "a", title: "Alex sync", error: .beingTranscribed)])
        #expect(report.message == MacMeetingMoveError.beingTranscribed.message)
    }

    @Test func messageListsRefusalsAndStaleRecords() {
        let report = MacMeetingMoveReport(
            destination: .context(.personal),
            moved: [MacMeetingMoved(oldKey: "a", newKey: "personal/a", recordUpdated: false)],
            unchanged: ["personal/z"],
            refused: [MacMeetingMoveRefusal(key: "b", title: "Budget", error: .nameTaken)],
            movedTitles: ["a": "Alex sync"])
        #expect(report.message == """
            Moved 2 of 3 meetings to Personal.
            \u{201C}Budget\u{201D}: A folder with the same name is already there. Neither folder was changed.
            \u{201C}Alex sync\u{201D}: moved, but its meeting.json still names the old context.
            """)
    }
}
