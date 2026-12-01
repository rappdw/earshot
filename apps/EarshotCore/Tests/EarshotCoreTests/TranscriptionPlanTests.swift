import Foundation
import Testing
import EarshotCore

struct TranscriptionPlanTests {
    private static let key = "0123456789abcdef"
    private static let id = TestEnv.jobID

    private func facts(_ phase: JobPhase? = nil, key: String = TranscriptionPlanTests.key,
                       failure: JobFailure? = nil,
                       _ edit: (inout MeetingTranscriptionFacts) -> Void = { _ in }) -> MeetingTranscriptionFacts {
        var facts = MeetingTranscriptionFacts(audioBytes: 4096, currentKey: .success(Self.key))
        if let phase {
            let hasID = phase == .waiting || phase == .done || phase == .deleting
            facts.saved = JobState(key: key, phase: phase, jobID: hasID ? Self.id : nil,
                                   startedAt: FakeClock.defaultStart,
                                   failure: phase == .failed
                                       ? (failure ?? JobFailure(reason: .failed, detail: "bad")) : nil)
        }
        edit(&facts)
        return facts
    }

    @Test func rule1BusyLeaves() {
        #expect(TranscriptionPlan.decide(facts { $0.isBusy = true; $0.hasTranscript = true }) == .leave)
    }

    @Test func rule2TranscriptFinishesStoredJobOrIsDone() {
        let done = facts(.done) { $0.hasTranscript = true }
        #expect(TranscriptionPlan.decide(done) == .finish(done.saved!))
        let deleting = facts(.deleting) { $0.hasTranscript = true }
        #expect(TranscriptionPlan.decide(deleting) == .finish(deleting.saved!))
        #expect(TranscriptionPlan.decide(facts(.waiting) { $0.hasTranscript = true }) == .show(.done))
        #expect(TranscriptionPlan.decide(facts { $0.hasTranscript = true }) == .show(.done))
    }

    @Test func rule3UnfinishedRecordingIsNotNeeded() {
        #expect(TranscriptionPlan.decide(facts { $0.isUnfinished = true }) == .show(.notNeeded))
    }

    @Test func rule4ShortOrMissingAudioIsNotNeeded() {
        #expect(TranscriptionPlan.decide(facts { $0.audioBytes = nil }) == .show(.notNeeded))
        #expect(TranscriptionPlan.decide(facts { $0.audioBytes = 1023 }) == .show(.notNeeded))
        #expect(TranscriptionPlan.decide(facts { $0.audioBytes = 1024 }) == .upload(startOver: false))
    }

    @Test func rule5IgnoredIsNotNeeded() {
        #expect(TranscriptionPlan.decide(facts { $0.isIgnored = true }) == .show(.notNeeded))
    }

    @Test func rule6RetryOfStoredFailureStartsOver() {
        let step = TranscriptionPlan.decide(facts(.failed) { $0.retryRequested = true })
        #expect(step == .upload(startOver: true))
    }

    @Test func rule7HeldFailureIsShown() {
        let held = TranscriptionStatus.failed(.couldNotStage)
        #expect(TranscriptionPlan.decide(facts(.submitting) { $0.held = held }) == .show(held))
    }

    @Test func rule8KeyProblemIsShown() {
        let step = TranscriptionPlan.decide(facts { $0.currentKey = .failure(.unknownLanguage) })
        #expect(step == .show(.failed(.unknownLanguage)))
    }

    @Test func rule9NoSavedStateUploads() {
        #expect(TranscriptionPlan.decide(facts()) == .upload(startOver: false))
    }

    @Test func rule10DeletingPollsEvenWhenKeyDiffers() {
        #expect(TranscriptionPlan.decide(facts(.deleting, key: "other")) == .poll)
    }

    @Test func rule11DifferentKeyUploadsAgain() {
        #expect(TranscriptionPlan.decide(facts(.waiting, key: "other")) == .upload(startOver: false))
    }

    @Test func rule12SubmittingWaitsOrUploads() {
        #expect(TranscriptionPlan.decide(facts(.submitting) { $0.uploadInFlight = true }) == .awaitUpload)
        #expect(TranscriptionPlan.decide(facts(.submitting)) == .upload(startOver: false))
    }

    @Test func rule13WaitingAndDonePoll() {
        #expect(TranscriptionPlan.decide(facts(.waiting)) == .poll)
        #expect(TranscriptionPlan.decide(facts(.done)) == .poll)
    }

    @Test func rule14StoredFailureIsShown() {
        let refused = JobFailure(reason: .refused, detail: "too big", status: 413)
        let step = TranscriptionPlan.decide(facts(.failed, failure: refused))
        #expect(step == .show(.failed(.refused(status: 413, detail: "too big"))))
    }

    @Test func heldUnreachableStillUploads() {
        let held = TranscriptionStatus.waitingForEarmark(.unreachable)
        #expect(TranscriptionPlan.decide(facts(.submitting) { $0.held = held }) == .upload(startOver: false))
        #expect(TranscriptionPlan.decide(facts(.waiting) { $0.held = held }) == .poll)
        let rejected = TranscriptionStatus.waitingForEarmark(.tokenRejected)
        #expect(TranscriptionPlan.decide(facts(.waiting) { $0.held = rejected }) == .poll)
    }

    @Test func retryClearsHeldFailure() {
        let held = TranscriptionStatus.failed(.earmarkError(status: 500, detail: "x"))
        #expect(TranscriptionPlan.decide(facts(.waiting) { $0.held = held }) == .show(held))
        #expect(TranscriptionPlan.decide(facts(.waiting) { $0.held = held; $0.retryRequested = true }) == .poll)
    }
}
