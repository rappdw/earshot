import Foundation
import Testing
import EarshotCore

struct RecordingChoiceTests {
    @Test func startsUnchosen() {
        let choice = RecordingChoice(start: MeetingContext.business)
        #expect(choice.value == .business)
        #expect(!choice.isChosen)
    }

    @Test func phoneStartsOnSettingsDefault() {
        #expect(RecordingChoices.phoneStart(EarshotSettings(defaultContext: .business)) == .business)
        #expect(RecordingChoices.phoneStart(EarshotSettings(defaultContext: .personal)) == .personal)
        #expect(RecordingChoices.phoneStart(EarshotSettings(defaultContext: nil)) == .business)
    }

    @Test func macStartsOnSettingsDefault() {
        #expect(RecordingChoices.macStart(EarshotSettings(defaultContext: .business)) == .context(.business))
        #expect(RecordingChoices.macStart(EarshotSettings(defaultContext: .personal)) == .context(.personal))
        #expect(RecordingChoices.macStart(EarshotSettings(defaultContext: nil)) == .meetingsFolder)
    }

    @Test func untouchedFollowsSettings() {
        var choice = RecordingChoice(start: RecordingDestination.meetingsFolder)
        choice.refresh(start: .context(.personal), locked: false)
        #expect(choice.value == .context(.personal))
        #expect(!choice.isChosen)
    }

    @Test func chosenIsKept() {
        var choice = RecordingChoice(start: RecordingDestination.context(.business))
        let picked = choice.choose(.meetingsFolder, locked: false)
        #expect(picked)
        choice.refresh(start: .context(.business), locked: false)
        #expect(choice.value == .meetingsFolder)
        #expect(choice.isChosen)
    }

    @Test func choosingSameValueCountsAsChosen() {
        var choice = RecordingChoice(start: MeetingContext.business)
        choice.choose(.business, locked: false)
        #expect(choice.isChosen)
        choice.refresh(start: .personal, locked: false)
        #expect(choice.value == .business)
    }

    @Test func lockedChooseChangesNothing() {
        var choice = RecordingChoice(start: MeetingContext.business)
        let picked = choice.choose(.personal, locked: true)
        #expect(!picked)
        #expect(choice.value == .business)
        #expect(!choice.isChosen)
    }

    @Test func lockedRefreshChangesNothing() {
        var choice = RecordingChoice(start: MeetingContext.business)
        choice.refresh(start: .personal, locked: true)
        #expect(choice.value == .business)
    }

    @Test func choicesPerPlatform() {
        #expect(RecordingChoices.phone == [.business, .personal])
        #expect(RecordingChoices.mac == RecordingDestination.allCases)
        #expect(RecordingChoices.mac == [.context(.business), .context(.personal), .meetingsFolder])
    }

    @Test func titles() {
        #expect(MeetingContext.business.title == "Business")
        #expect(MeetingContext.personal.title == "Personal")
    }
}
