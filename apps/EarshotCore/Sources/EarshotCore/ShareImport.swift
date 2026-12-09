import Foundation

public enum ShareImportStep: Sendable, Equatable {
    case add(LinkEntry)
    case adopt(entryID: String, job: JobState)
    /// Remove the file; queue the job for deletion when non-nil.
    case drop(deleteJob: JobID?)
    /// Leave the file for the next pass.
    case wait
}

public enum ShareImport {
    /// The rules of DESIGN 4.18, first match wins. Pure.
    public static func decide(_ handoff: ShareHandoff, entries: [LinkEntry], busy: Set<String>,
                              madeLinks: Set<LinkIdentity>, settings: EarshotSettings) -> ShareImportStep {
        let job = handoff.jobID
        let identity = handoff.link.identity
        // 1. already imported
        if entries.contains(where: { $0.id == handoff.id }) { return .drop(deleteJob: nil) }
        // 2. the job is followed by an entry already
        if let job, entries.contains(where: { $0.job.jobID == job }) { return .drop(deleteJob: nil) }
        let key = try? LinkJob(link: handoff.link, options: handoff.options).requestKey()
        // 3. the link is listed
        if let entry = entries.first(where: { $0.link.identity == identity }) {
            guard let job else { return .drop(deleteJob: nil) }
            if entry.job.jobID != nil { return .drop(deleteJob: job) }
            if busy.contains(entry.id) { return .wait }
            if entry.job.phase == .submitting || entry.job.phase == .failed, handoff.options == entry.options {
                return .adopt(entryID: entry.id,
                              job: JobState(key: entry.job.key, phase: .waiting, jobID: job,
                                            startedAt: entry.job.startedAt, submittedAt: handoff.sharedAt))
            }
            return .drop(deleteJob: job)
        }
        // 4. already a meeting
        if madeLinks.contains(identity) { return .drop(deleteJob: job) }
        // 5. no key: an unknown language
        guard let key else { return .drop(deleteJob: job) }
        // 6. a new item
        let state: JobState
        if let job {
            state = JobState(key: key, phase: .waiting, jobID: job, startedAt: handoff.sharedAt,
                             submittedAt: handoff.sharedAt)
        } else {
            state = JobState(key: key, phase: .submitting, startedAt: handoff.sharedAt)
        }
        return .add(LinkEntry(id: handoff.id, link: handoff.link, addedAt: handoff.sharedAt,
                              context: RecordingChoices.phoneStart(settings),
                              initialPrompt: handoff.initialPrompt, language: handoff.language, job: state))
    }
}
