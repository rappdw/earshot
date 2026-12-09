import Foundation
import Testing
import EarshotCore

struct LinkPlanTests {
    private func facts(_ phase: JobPhase, jobID: JobID? = nil, failure: JobFailure? = nil, busy: Bool = false,
                       held: LinkStatus? = nil, retry: Bool = false) -> LinkFacts {
        LinkFacts(saved: JobState(key: "k", phase: phase, jobID: jobID, resubmits: 0, failure: failure),
                  isBusy: busy, held: held, retryRequested: retry)
    }

    private let failure = JobFailure(reason: .failed, detail: "The link did not lead to audio that earmark can read.")

    @Test func busyLeavesEverything() {
        for phase in JobPhase.allCases {
            let id: JobID? = [.waiting, .done, .deleting].contains(phase) ? LinkServer.jobID : nil
            let f: JobFailure? = phase == .failed ? failure : nil
            #expect(LinkPlan.decide(facts(phase, jobID: id, failure: f, busy: true, retry: true)) == .leave)
        }
    }

    @Test func savedFailureIsShownOrStartedOver() {
        #expect(LinkPlan.decide(facts(.failed, failure: failure))
                == .show(.failed(.earmark(detail: failure.detail))))
        #expect(LinkPlan.decide(facts(.failed, failure: failure, retry: true)) == .startOver)
        // a saved failure wins over a held wait
        #expect(LinkPlan.decide(facts(.failed, failure: failure, held: .waitingForEarmark(.unreachable)))
                == .show(.failed(.earmark(detail: failure.detail))))
        let unsupported = JobFailure(reason: .refused, detail: LinksUnsupportedError.message, status: nil)
        #expect(LinkPlan.decide(facts(.failed, failure: unsupported)) == .show(.failed(.unsupported)))
        let refused = JobFailure(reason: .refused, detail: "This links to a whole show.", status: 422)
        #expect(LinkPlan.decide(facts(.failed, failure: refused))
                == .show(.failed(.earmark(detail: "This links to a whole show."))))
    }

    @Test func heldFailureWaitsForRetry() {
        let held = LinkStatus.failed(.earmarkError(status: 500, detail: "x"))
        #expect(LinkPlan.decide(facts(.waiting, jobID: LinkServer.jobID, held: held)) == .show(held))
        #expect(LinkPlan.decide(facts(.submitting, held: held, retry: true)) == .run)
    }

    @Test func everythingElseRuns() {
        #expect(LinkPlan.decide(facts(.submitting)) == .run)
        #expect(LinkPlan.decide(facts(.waiting, jobID: LinkServer.jobID)) == .run)
        #expect(LinkPlan.decide(facts(.done, jobID: LinkServer.jobID)) == .run)
        #expect(LinkPlan.decide(facts(.deleting, jobID: LinkServer.jobID)) == .run)
        // a held wait is tried again by the next pass
        for reason in WaitReason.allCases {
            #expect(LinkPlan.decide(facts(.submitting, held: .waitingForEarmark(reason))) == .run)
        }
    }

    @Test func statusTexts() {
        #expect(LinkStatus.sending.text == "Sending to earmark")
        #expect(LinkStatus.waiting.text == "Waiting")
        #expect(LinkStatus.transcribing.text == "Transcribing")
        #expect(LinkStatus.waitingForEarmark(.unreachable).text
                == TranscriptionStatus.waitingForEarmark(.unreachable).text)
        #expect(LinkStatus.waitingForEarmark(.tokenRejected).text
                == TranscriptionStatus.waitingForEarmark(.tokenRejected).text)
        #expect(LinkStatus.failed(.earmark(detail: "Exactly this.")).text == "Exactly this.")
        for empty in ["", "failed", "skipped"] {
            #expect(LinkStatus.failed(.earmark(detail: empty)).text == "earmark could not transcribe this link.")
        }
        #expect(LinkStatus.failed(.unsupported).text
                == "This earmark cannot transcribe links yet. Update earmark, then tap Retry.")
        #expect(LinkStatus.failed(.lost).text == "earmark lost the job several times.")
        #expect(LinkStatus.failed(.earmarkError(status: 500, detail: "boom")).text
                == TranscriptionProblem.earmarkError(status: 500, detail: "boom").message)
        #expect(LinkStatus.failed(.unknownLanguage).text == TranscriptionProblem.unknownLanguage.message)
        #expect(LinkStatus.failed(.couldNotSave).text == "SoundMargin could not save the transcript.")
        #expect(LinkStatus.failed(.unexpected).text == "Something went wrong. Tap Retry.")
        #expect(LinkStatus.failed(.lost).canRetry && LinkStatus.failed(.lost).isFailure)
        #expect(!LinkStatus.waiting.canRetry && !LinkStatus.waitingForEarmark(.unreachable).isFailure)
    }

    @Test func problemFromFailure() {
        #expect(LinkProblem(JobFailure(reason: .failed, detail: "a")) == .earmark(detail: "a"))
        #expect(LinkProblem(JobFailure(reason: .skipped, detail: "b")) == .earmark(detail: "b"))
        #expect(LinkProblem(JobFailure(reason: .lost, detail: JobFailure.lostDetail)) == .lost)
        #expect(LinkProblem(JobFailure(reason: .emptySummary, detail: "")) == .unexpected)
    }

    @Test func addRefusalTexts() {
        #expect(LinkAddRefusal.invalid(.notHTTP).message == LinkInputProblem.notHTTP.message)
        #expect(LinkAddRefusal.alreadyListed.message == "This link is already in the list.")
        #expect(LinkAddRefusal.notSetUp.message == "SoundMargin is not connected to earmark yet. Open Settings first.")
        #expect(LinkAddRefusal.unknownLanguage.message == TranscriptionProblem.unknownLanguage.message)
        #expect(LinkAddRefusal.couldNotSave.message
                == "SoundMargin could not save the link. Unlock the iPhone or free some space, then try again.")
    }
}
