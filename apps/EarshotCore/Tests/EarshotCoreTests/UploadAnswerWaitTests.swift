import Foundation
import Testing
import EarshotCore

struct UploadAnswerWaitTests {
    private let now = FakeClock.defaultStart

    @Test func thresholdIsTwoMinutes() {
        #expect(UploadAnswerWait.threshold == 120)
    }

    @Test func unknownSentTimeKeepsThePercent() {
        #expect(UploadAnswerWait.status(percent: 40, sentAt: nil, now: now) == .uploading(percent: 40))
        #expect(UploadAnswerWait.status(percent: nil, sentAt: nil, now: now) == .uploading(percent: nil))
        #expect(UploadAnswerWait.remaining(sentAt: nil, now: now) == nil)
    }

    @Test func underThresholdShowsHundred() {
        let sent = now.addingTimeInterval(-119)
        #expect(UploadAnswerWait.status(percent: nil, sentAt: sent, now: now) == .uploading(percent: 100))
        #expect(UploadAnswerWait.status(percent: 100, sentAt: sent, now: now) == .uploading(percent: 100))
        #expect(UploadAnswerWait.status(percent: 40, sentAt: sent, now: now) == .uploading(percent: 40))
        #expect(UploadAnswerWait.remaining(sentAt: sent, now: now) == 1)
    }

    @Test func atThresholdAwaitsAnswer() {
        for age in [120.0, 3600.0] {
            let sent = now.addingTimeInterval(-age)
            #expect(UploadAnswerWait.status(percent: 100, sentAt: sent, now: now) == .awaitingAnswer)
            #expect(UploadAnswerWait.remaining(sentAt: sent, now: now) == nil)
        }
    }

    @Test func clockBeforeSentTimeWaitsWholeThreshold() {
        let sent = now.addingTimeInterval(50)
        #expect(UploadAnswerWait.status(percent: nil, sentAt: sent, now: now) == .uploading(percent: 100))
        #expect(UploadAnswerWait.remaining(sentAt: sent, now: now) == 120)
    }
}

struct TranscriptionStatusAnswerTests {
    @Test func awaitingAnswerText() {
        let text = TranscriptionStatus.awaitingAnswer.text
        #expect(text == "Uploading, waiting for earmark's answer. Nothing is lost; SoundMargin keeps trying.")
        #expect(text.contains("Nothing is lost"))
        #expect(text.contains("keeps trying"))
        #expect(!text.contains("Tap"))
        #expect(!text.contains("Retry"))
    }

    @Test func awaitingAnswerIsInFlightWithoutRetry() {
        let status = TranscriptionStatus.awaitingAnswer
        #expect(status.isInFlight)
        #expect(!status.canRetry)
        #expect(!status.isDone)
        #expect(status.text(for: .mac) == status.text)
    }
}
