import Foundation
import Testing
import EarshotCore

struct CallEndTextTests {
    @Test func textsAreFixed() {
        #expect(CallEndText.line == "The call seems to have ended. Stop the recording?")
        #expect(CallEndText.stopButton == "Stop")
        #expect(CallEndText.keepButton == "Keep Recording")
        #expect(CallEndText.notificationTitle == "The call seems to have ended")
        #expect(CallEndText.notificationBody == "SoundMargin is still recording. Stop the recording, or keep recording?")
        #expect(CallEndText.notificationID == "earshot-call-ended")
        #expect(CallEndText.categoryID == "earshot-call-ended")
        #expect(CallEndText.stopActionID == "earshot-call-end-stop")
        #expect(CallEndText.keepActionID == "earshot-call-end-keep")
        #expect(CallEndText.questionKey == "question")
        #expect(CallEndWatch.quietSeconds == 10)
    }

    @Test func actionsMapToAnswers() {
        #expect(CallEndAnswer(actionIdentifier: "earshot-call-end-stop") == .stop)
        #expect(CallEndAnswer(actionIdentifier: "earshot-call-end-keep") == .keep)
        #expect(CallEndAnswer(actionIdentifier: "com.apple.UNNotificationDefaultActionIdentifier") == nil)
        #expect(CallEndAnswer(actionIdentifier: "com.apple.UNNotificationDismissActionIdentifier") == nil)
        #expect(CallEndAnswer(actionIdentifier: "") == nil)
        #expect(CallEndAnswer.allCases.map(\.rawValue) == ["stop", "keep"])
    }

    @Test func typesAreNotDescribable() {
        func isDescribable(_ value: Any) -> Bool {
            value is CustomStringConvertible || value is CustomDebugStringConvertible || value is Encodable
        }
        #expect(!isDescribable(CallEndWatch(recordingID: "r")))
        #expect(!isDescribable(CallEndEvent.none))
        #expect(!isDescribable(CallEndAnswerOutcome.ignored))
    }

    @Test func textsNameNoDevice() {
        let texts = [CallEndText.line, CallEndText.notificationTitle, CallEndText.notificationBody]
        for device in FollowFixtures.all {
            for text in texts {
                #expect(!text.contains(device.name))
                #expect(!text.contains(device.uid))
            }
        }
    }
}
