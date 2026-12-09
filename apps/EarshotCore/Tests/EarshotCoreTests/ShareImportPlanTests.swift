import Foundation
import Testing
import EarshotCore

/// Each rule of the import (DESIGN 4.18), in order, on plain values.
struct ShareImportPlanTests {
    private static let id1 = "11111111-1111-4111-8111-111111111111"
    private static let id2 = "22222222-2222-4222-8222-222222222222"
    private static let jobA = JobID("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")!
    private static let jobB = JobID("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")!
    private static let shared = Date(timeIntervalSince1970: 1_795_856_400)
    private static let started = Date(timeIntervalSince1970: 1_795_856_000)
    private static let settings = EarshotSettings(defaultContext: .personal)

    private func address(_ text: String = LinkHarness.youtube) throws -> LinkAddress {
        guard case .success(let value) = LinkAddress.check(text) else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    private func key(_ text: String = LinkHarness.youtube, prompt: String? = nil, language: String? = nil) throws -> String {
        try LinkJob(link: try address(text), options: LinkOptions(initialPrompt: prompt, language: language)).requestKey()
    }

    private func handoff(id: String = ShareImportPlanTests.id1, link: String = LinkHarness.youtube,
                         job: JobID? = nil, prompt: String? = nil, language: String? = nil) throws -> ShareHandoff {
        ShareHandoff(id: id, link: try address(link), sharedAt: Self.shared, initialPrompt: prompt,
                     language: language, jobID: job)
    }

    private func entry(id: String = ShareImportPlanTests.id2, link: String = LinkHarness.youtube,
                       phase: JobPhase = .submitting, job: JobID? = nil, key: String? = nil) throws -> LinkEntry {
        LinkEntry(id: id, link: try address(link), addedAt: Self.started, context: .business,
                  initialPrompt: nil, language: nil,
                  job: JobState(key: try key ?? self.key(link), phase: phase, jobID: job, startedAt: Self.started))
    }

    private func decide(_ handoff: ShareHandoff, entries: [LinkEntry] = [], busy: Set<String> = [],
                        made: Set<LinkIdentity> = []) -> ShareImportStep {
        ShareImport.decide(handoff, entries: entries, busy: busy, madeLinks: made, settings: Self.settings)
    }

    // MARK: 1 and 2

    @Test func ruleOneAlreadyImported() throws {
        let same = try entry(id: Self.id1, link: "https://example.invalid/other", job: Self.jobB)
        #expect(decide(try handoff(job: Self.jobA), entries: [same]) == .drop(deleteJob: nil))
        #expect(decide(try handoff(), entries: [same]) == .drop(deleteJob: nil))
    }

    @Test func ruleTwoTheJobIsFollowed() throws {
        let following = try entry(link: "https://example.invalid/a", phase: .waiting, job: Self.jobA)
        let step = decide(try handoff(link: "https://example.invalid/a?si=other", job: Self.jobA), entries: [following])
        #expect(step == .drop(deleteJob: nil))
    }

    @Test func ruleOneBeatsRuleTwoAndThree() throws {
        let both = try entry(id: Self.id1, phase: .waiting, job: Self.jobA)
        #expect(decide(try handoff(job: Self.jobA), entries: [both], busy: [Self.id1]) == .drop(deleteJob: nil))
    }

    // MARK: 3

    @Test func ruleThreeSameLink() throws {
        // shared without a job: the entry has it
        #expect(decide(try handoff(), entries: [try entry()]) == .drop(deleteJob: nil))
        // the entry follows its own job: the shared job is never followed
        #expect(decide(try handoff(job: Self.jobB), entries: [try entry(phase: .waiting, job: Self.jobA)])
                == .drop(deleteJob: Self.jobB))
        // the entry is running: wait
        #expect(decide(try handoff(job: Self.jobB), entries: [try entry()], busy: [Self.id2]) == .wait)
    }

    @Test func ruleThreeAdoptsWhenThePromptAndLanguageMatch() throws {
        let waitingToSend = try entry(phase: .submitting)
        let step = decide(try handoff(job: Self.jobB), entries: [waitingToSend])
        let adopted = JobState(key: waitingToSend.job.key, phase: .waiting, jobID: Self.jobB,
                               startedAt: Self.started, submittedAt: Self.shared)
        #expect(step == .adopt(entryID: Self.id2, job: adopted))
        // a failed entry (a refusal, or an old earmark) is adopted the same way
        let failed = try entry(phase: .failed)
        #expect(decide(try handoff(job: Self.jobB), entries: [failed])
                == .adopt(entryID: Self.id2, job: JobState(key: failed.job.key, phase: .waiting, jobID: Self.jobB,
                                                           startedAt: Self.started, submittedAt: Self.shared)))
    }

    @Test func ruleThreeDropsWhenTheOptionsDiffer() throws {
        let other = try entry(phase: .submitting)
        #expect(decide(try handoff(job: Self.jobB, language: "en"), entries: [other]) == .drop(deleteJob: Self.jobB))
        #expect(decide(try handoff(job: Self.jobB, prompt: "Alex"), entries: [other]) == .drop(deleteJob: Self.jobB))
        // a phase that cannot take a job
        let done = try entry(phase: .done)
        #expect(decide(try handoff(job: Self.jobB), entries: [done]) == .drop(deleteJob: Self.jobB))
        // the same options adopt whatever the key says: the key also holds the text
        let otherKey = try entry(phase: .submitting, key: "not-this-key")
        if case .adopt = decide(try handoff(job: Self.jobB), entries: [otherKey]) {} else {
            Issue.record("the options decide, not the key")
        }
    }

    @Test func ruleThreeBeatsRuleFour() throws {
        let made: Set<LinkIdentity> = [.youtube(videoID: "k3Jx9Qp2LmA")]
        #expect(decide(try handoff(job: Self.jobB), entries: [try entry()], busy: [Self.id2], made: made) == .wait)
    }

    // MARK: 4 to 6

    @Test func ruleFourAlreadyAMeeting() throws {
        let made: Set<LinkIdentity> = [.youtube(videoID: "k3Jx9Qp2LmA")]
        #expect(decide(try handoff(job: Self.jobB), made: made) == .drop(deleteJob: Self.jobB))
        #expect(decide(try handoff(), made: made) == .drop(deleteJob: nil))
        // another link is not a meeting
        if case .add = decide(try handoff(link: "https://example.invalid/b"), made: made) {} else {
            Issue.record("a link that is not a meeting is added")
        }
    }

    @Test func ruleFiveUnknownLanguage() throws {
        let step = decide(try handoff(job: Self.jobB, language: "xx"))
        #expect(step == .drop(deleteJob: Self.jobB))
        #expect(decide(try handoff(language: "xx")) == .drop(deleteJob: nil))
    }

    @Test func ruleSixAddsAWaitingEntryWhenThereIsAJob() throws {
        let step = decide(try handoff(job: Self.jobB, prompt: "Alex, earmark", language: "en"))
        guard case .add(let added) = step else { Issue.record("expected add, got \(step)"); return }
        #expect(added.id == Self.id1)
        #expect(added.link.text == LinkHarness.youtube)
        #expect(added.addedAt == Self.shared)
        #expect(added.context == .personal, "RecordingChoices.phoneStart of the settings")
        #expect(added.initialPrompt == "Alex, earmark")
        #expect(added.language == "en")
        #expect(added.folder == nil)
        let expectedKey = try key(prompt: "Alex, earmark", language: "en")
        #expect(added.job == JobState(key: expectedKey, phase: .waiting, jobID: Self.jobB, startedAt: Self.shared,
                                      submittedAt: Self.shared))
    }

    @Test func ruleSixAddsASubmittingEntryWithoutAJob() throws {
        let step = decide(try handoff())
        guard case .add(let added) = step else { Issue.record("expected add, got \(step)"); return }
        let expectedKey = try key()
        #expect(added.job == JobState(key: expectedKey, phase: .submitting, startedAt: Self.shared))
        #expect(added.job.jobID == nil && added.job.submittedAt == nil)
    }

    @Test func otherLinksDoNotMatch() throws {
        let unrelated = try entry(link: "https://example.invalid/unrelated", phase: .waiting, job: Self.jobA)
        let step = decide(try handoff(job: Self.jobB), entries: [unrelated], busy: [Self.id2])
        if case .add = step {} else { Issue.record("expected add, got \(step)") }
    }
}

extension ShareImportPlanTests {
    @Test func otherSiIsTheSameLinkInEveryRule() throws {
        let listed = try entry(link: LinkHarness.youtube + "?si=aaaa", phase: .waiting, job: Self.jobA)
        let other = LinkHarness.youtube + "?si=bbbb"
        // rule 3: the entry follows its own job, the shared one is dropped and deleted
        #expect(decide(try handoff(link: other, job: Self.jobB), entries: [listed]) == .drop(deleteJob: Self.jobB))
        #expect(decide(try handoff(link: other), entries: [listed]) == .drop(deleteJob: nil))
        // adopt with another si: the entry's key differs, the options do not
        let waiting = try entry(link: LinkHarness.youtube + "?si=aaaa", phase: .submitting)
        let step = decide(try handoff(link: other, job: Self.jobB), entries: [waiting])
        #expect(step == .adopt(entryID: Self.id2, job: JobState(key: waiting.job.key, phase: .waiting, jobID: Self.jobB,
                                                                 startedAt: Self.started, submittedAt: Self.shared)))
        // rule 4 by identity
        let made: Set<LinkIdentity> = [.youtube(videoID: "k3Jx9Qp2LmA")]
        #expect(decide(try handoff(link: "https://www.youtube.com/watch?v=k3Jx9Qp2LmA&si=zz", job: Self.jobB), made: made)
                == .drop(deleteJob: Self.jobB))
    }

    @Test func firstEntryInLedgerOrderWins() throws {
        let first = try entry(id: Self.id2, link: LinkHarness.youtube + "?si=a", phase: .waiting, job: Self.jobA)
        let second = try entry(id: "33333333-3333-4333-8333-333333333333", link: LinkHarness.youtube + "?si=b")
        #expect(decide(try handoff(job: Self.jobB), entries: [first, second]) == .drop(deleteJob: Self.jobB))
        #expect(decide(try handoff(job: Self.jobB), entries: [second, first]) != .drop(deleteJob: Self.jobB))
    }
}
