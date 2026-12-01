import Foundation
import Testing
import EarshotCore

struct SummaryPlanTests {
    private static let job = TestEnv.jobID

    private func facts(hasTranscript: Bool = true, isBusy: Bool = false, saved: JobState? = nil,
                       key: Result<String, SummaryProblem>? = nil, held: SummaryStatus? = nil,
                       tapped: Bool = false) -> MeetingSummaryFacts {
        MeetingSummaryFacts(hasTranscript: hasTranscript, isBusy: isBusy, saved: saved, currentKey: key,
                            held: held, tapped: tapped)
    }

    private func state(_ phase: JobPhase, key: String = "k1", failure: JobFailure? = nil) -> JobState {
        JobState(key: key, phase: phase, jobID: phase == .submitting || phase == .failed ? nil : Self.job,
                 failure: failure)
    }

    @Test func rule1BusyLeaves() {
        #expect(SummaryPlan.decide(facts(isBusy: true, saved: state(.waiting), key: .success("k1"), tapped: true)) == .leave)
    }

    @Test func rule2NoTranscriptShowsNone() {
        #expect(SummaryPlan.decide(facts(hasTranscript: false, saved: state(.waiting), tapped: true)) == .show(.none))
    }

    @Test func rule3TapWithKeyProblemShowsIt() {
        let step = SummaryPlan.decide(facts(saved: state(.failed), key: .failure(.transcriptEmpty), tapped: true))
        #expect(step == .show(.failed(.transcriptEmpty)))
    }

    @Test(arguments: [JobPhase.failed, JobPhase.deleting])
    func rule4TapOverFailedOrDeletingStartsOver(phase: JobPhase) {
        let saved = state(phase, failure: phase == .failed ? JobFailure(reason: .failed, detail: "x") : nil)
        #expect(SummaryPlan.decide(facts(saved: saved, key: .success("k1"), tapped: true)) == .run(startOver: true))
    }

    @Test(arguments: [JobPhase.submitting, JobPhase.waiting, JobPhase.done])
    func rule5TapOtherwiseRuns(phase: JobPhase) {
        #expect(SummaryPlan.decide(facts(saved: state(phase), key: .success("k1"), tapped: true)) == .run(startOver: false))
        #expect(SummaryPlan.decide(facts(saved: nil, key: .success("k1"), tapped: true)) == .run(startOver: false))
    }

    @Test func rule6HeldFailureIsShown() {
        let held = SummaryStatus.failed(.couldNotSave)
        #expect(SummaryPlan.decide(facts(saved: state(.done), key: .success("k1"), held: held)) == .show(held))
    }

    @Test func rule7NoSavedStateShowsNone() {
        #expect(SummaryPlan.decide(facts()) == .show(.none))
    }

    @Test func rule8SavedFailureIsShown() {
        let failure = JobFailure(reason: .failed, detail: "the summary was cut off at 99 tokens")
        let step = SummaryPlan.decide(facts(saved: state(.failed, failure: failure)))
        #expect(step == .show(.failed(.earmark(failure.summaryFailure))))
        #expect(failure.summaryFailure.reason == .cutOff)
        #expect(SummaryPlan.decide(facts(saved: state(.failed, failure: nil))) == .show(.failed(.unexpected)))
    }

    @Test func rule9DeletingIsFinishedNeverRun() {
        let saved = state(.deleting)
        #expect(SummaryPlan.decide(facts(saved: saved, key: .success("another"))) == .finish(saved))
        #expect(SummaryPlan.decide(facts(saved: saved, key: nil)) == .finish(saved))
    }

    @Test(arguments: [JobPhase.submitting, JobPhase.waiting, JobPhase.done])
    func rule10StaleStateIsNotResumed(phase: JobPhase) {
        #expect(SummaryPlan.decide(facts(saved: state(phase), key: .success("another"))) == .show(.none))
        #expect(SummaryPlan.decide(facts(saved: state(phase), key: .failure(.transcriptUnreadable))) == .show(.none))
        #expect(SummaryPlan.decide(facts(saved: state(phase), key: nil)) == .show(.none))
    }

    @Test(arguments: [JobPhase.submitting, JobPhase.waiting, JobPhase.done])
    func rule11MatchingStateResumes(phase: JobPhase) {
        #expect(SummaryPlan.decide(facts(saved: state(phase), key: .success("k1"))) == .run(startOver: false))
    }

    @Test func heldWaitStillResumes() {
        for wait in [WaitReason.unreachable, .tokenRejected] {
            let step = SummaryPlan.decide(facts(saved: state(.submitting), key: .success("k1"),
                                                held: .waitingForEarmark(wait)))
            #expect(step == .run(startOver: false))
        }
    }
}
