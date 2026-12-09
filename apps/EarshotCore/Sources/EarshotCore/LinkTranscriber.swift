import Foundation

/// The local notification for a finished link. It names nothing: it shows on the lock screen.
public struct LinkReadyNotice: Sendable, Equatable {
    public static let title = "Transcript ready"
    public static let body = "A link has been transcribed. Open \(AppName.display) to read it."
    public static let identifierPrefix = "earshot.link."

    /// identifierPrefix + the job's request key.
    public let identifier: String

    public init(requestKey: String) {
        identifier = Self.identifierPrefix + requestKey
    }
}

public enum LinkAddRefusal: Error, Sendable, Equatable {
    case invalid(LinkInputProblem), alreadyListed, notSetUp, unknownLanguage, couldNotSave

    public var message: String {
        switch self {
        case .invalid(let problem): return problem.message
        case .alreadyListed: return "This link is already in the list."
        case .notSetUp: return "\(AppName.display) is not connected to earmark yet. Open Settings first."
        case .unknownLanguage: return TranscriptionProblem.unknownLanguage.message
        case .couldNotSave:
            return "\(AppName.display) could not save the link. Unlock the iPhone or free some space, then try again."
        }
    }
}

public struct LinkTranscriberEnvironment: Sendable {
    /// <Application Support>/Meetings
    public var root: URL
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    /// nil when no server or token is stored. Its transport is the app's TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public var settings: @Sendable () async -> EarshotSettings
    public var notify: @Sendable (LinkReadyNotice) async -> Void
    /// Every row, newest added first, whenever an entry or a status changes.
    public var rowsChanged: @Sendable ([LinkRow]) async -> Void
    /// Where the jobs of removed links wait for their DELETE. nil: one DELETE right away.
    public var deletions: EarmarkDeletionQueue?
    /// Called with the folder name after a meeting is made.
    public var filesChanged: @Sendable (String) async -> Void
    /// Asks for the summary model to be warmed. Must return at once.
    public var warmSummaryModel: @Sendable (SummaryWarmTrigger) -> Void
    /// Called on the staging folder before any file is written in it.
    public var protectFolder: @Sendable (URL) throws -> Void
    /// The App Group inbox; nil on the Mac, in 24u's tests, and when the group is unavailable.
    public var shareInbox: ShareInbox?

    public init(root: URL, clock: any Clock, timeZone: TimeZone,
                policy: JobRunnerPolicy = JobRunnerPolicy(), logger: AppLogger,
                makeClient: @escaping @Sendable () async -> EarmarkClient?,
                settings: @escaping @Sendable () async -> EarshotSettings,
                notify: @escaping @Sendable (LinkReadyNotice) async -> Void,
                rowsChanged: @escaping @Sendable ([LinkRow]) async -> Void,
                deletions: EarmarkDeletionQueue? = nil,
                filesChanged: @escaping @Sendable (String) async -> Void = { _ in },
                warmSummaryModel: @escaping @Sendable (SummaryWarmTrigger) -> Void = { _ in },
                protectFolder: @escaping @Sendable (URL) throws -> Void = { _ in },
                shareInbox: ShareInbox? = nil) {
        self.root = root
        self.clock = clock
        self.timeZone = timeZone
        self.policy = policy
        self.logger = logger
        self.makeClient = makeClient
        self.settings = settings
        self.notify = notify
        self.rowsChanged = rowsChanged
        self.deletions = deletions
        self.filesChanged = filesChanged
        self.warmSummaryModel = warmSummaryModel
        self.protectFolder = protectFolder
        self.shareInbox = shareInbox
    }
}

/// Follows the links in the ledger: sends them, polls earmark while the app runs,
/// and makes the meeting folder when the transcript is ready. Every decision is
/// here so `swift test` reaches it; the app only wires it (DESIGN 4.17).
public actor LinkTranscriber {
    private let env: LinkTranscriberEnvironment
    private let ledger: LinkLedger
    private var statusMap: [String: LinkStatus] = [:]
    /// In-memory failures and waits; a relaunch forgets them.
    private var held: [String: LinkStatus] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var taskTokens: [String: UUID] = [:]
    private var passRunning = false
    private var rerun = false
    private var pendingRetries: Set<String> = []

    public init(environment: LinkTranscriberEnvironment) {
        env = environment
        ledger = LinkLedger(fileURL: PhoneMeetingsLocation.linkLedger(root: environment.root),
                            logger: environment.logger)
    }

    // MARK: Public

    /// Checks and saves the link, then runs a pass (which sends it). Returns once the
    /// pass has spawned its work, never waiting for earmark's answer.
    public func add(_ text: String) async -> Result<LinkRow, LinkAddRefusal> {
        let link: LinkAddress
        switch LinkAddress.check(text) {
        case .failure(let problem): return .failure(.invalid(problem))
        case .success(let checked): link = checked
        }
        guard await env.makeClient() != nil else { return .failure(.notSetUp) }
        let settings = await env.settings()
        let entry: LinkEntry
        do {
            entry = try LinkEntry.new(link, settings: settings, now: env.clock.now())
        } catch {
            return .failure(.unknownLanguage)
        }
        do {
            try ledger.add(entry)
        } catch LinkLedgerError.alreadyListed {
            return .failure(.alreadyListed)
        } catch {
            return .failure(.couldNotSave)
        }
        env.logger.info("link added")
        await setStatus(entry.id, .sending)
        await runPass()
        return .success(rows().first { $0.id == entry.id }
            ?? LinkRow(id: entry.id, title: link.host, addedAt: entry.addedAt, status: .sending))
    }

    /// One pass over the ledger. Returns once polls are spawned, not when they finish.
    public func runPass() async {
        if passRunning {
            rerun = true
            return
        }
        passRunning = true
        repeat {
            rerun = false
            let retries = pendingRetries
            pendingRetries = []
            await performPass(retrying: retries)
        } while rerun
        passRunning = false
    }

    /// Clears the held status and runs a pass with a retry for the entry.
    public func retry(id: String) async {
        held[id] = nil
        pendingRetries.insert(id)
        await runPass()
    }

    /// Stops the entry's task, removes it, queues its job id for deletion, removes its
    /// staging folder. False when there was no such entry.
    @discardableResult
    public func remove(id: String) async -> Bool {
        let task = tasks[id]
        task?.cancel()
        await task?.value
        held[id] = nil
        statusMap[id] = nil
        let removed: LinkEntry?
        do {
            removed = try ledger.remove(id: id)
        } catch {
            return false
        }
        guard let removed else { return false }
        if let jobID = removed.job.jobID {
            await discard(jobID)
        }
        try? FileManager.default.removeItem(at: LinkMeeting.stagingURL(root: env.root, id: id))
        env.logger.info("link removed")
        await publishRows()
        return true
    }

    /// Every link in the ledger with its status, newest added first.
    public func rows() -> [LinkRow] {
        let entries = (try? ledger.entries()) ?? []
        let ordered = entries.enumerated().sorted { a, b in
            a.element.addedAt != b.element.addedAt ? a.element.addedAt > b.element.addedAt : a.offset > b.offset
        }.map(\.element)
        return ordered.map { entry in
            LinkRow(id: entry.id, title: entry.link.host, addedAt: entry.addedAt,
                    status: statusMap[entry.id] ?? Self.defaultStatus(entry))
        }
    }

    /// True while any poll task is running.
    public var hasWork: Bool { !tasks.isEmpty }

    /// Awaits every task spawned so far (and those they spawn) until none is left.
    public func waitForIdle() async {
        while true {
            let pending = Array(tasks.values)
            if pending.isEmpty { return }
            for task in pending { await task.value }
        }
    }

    // MARK: Pass

    private func performPass(retrying: Set<String>) async {
        guard let client = await env.makeClient() else { return }
        let settings = await env.settings()
        await importShares(settings: settings)
        let entries: [LinkEntry]
        do {
            entries = try ledger.entries()
        } catch {
            env.logger.info("link ledger cannot be read yet")
            return
        }
        LinkMeeting.sweepStaging(in: env.root, keeping: Set(entries.map(\.id)))
        for entry in entries {
            let id = entry.id
            let facts = LinkFacts(saved: entry.job, isBusy: tasks[id] != nil, held: held[id],
                                  retryRequested: retrying.contains(id))
            switch LinkPlan.decide(facts) {
            case .leave:
                break
            case .show(let status):
                await setStatus(id, status)
            case .run:
                spawnPoll(id, client: client)
            case .startOver:
                do {
                    let restarted = try entry.restarted(settings: settings, now: env.clock.now())
                    try ledger.update(id: id) { $0 = restarted }
                    held[id] = nil
                    statusMap[id] = nil
                    spawnPoll(id, client: client)
                } catch is EarmarkRequestError {
                    await hold(id, .failed(.unknownLanguage))
                } catch LinkLedgerError.entryGone {
                    continue
                } catch {
                    await hold(id, .failed(.couldNotSave))
                }
            }
        }
        let known = Set(entries.map(\.id))
        for id in Array(statusMap.keys) where !known.contains(id) { statusMap[id] = nil }
        for id in Array(held.keys) where !known.contains(id) { held[id] = nil }
        await publishRows()
    }

    // MARK: Shared links (DESIGN 4.18)

    /// Reads every handoff the share extension left in the App Group and puts its result in the
    /// ledger, oldest first. A file is removed only after the ledger holds its result, so a kill at
    /// any point repeats a step harmlessly.
    private func importShares(settings: EarshotSettings) async {
        guard let inbox = env.shareInbox else { return }
        do {
            try inbox.prepare(protect: env.protectFolder)
        } catch {
            env.logger.error("shared links folder could not be prepared")
            return
        }
        let handoffs = inbox.collect(logger: env.logger)
        if handoffs.isEmpty { return }
        let made = LinkMeeting.madeLinks(in: env.root)
        var imported = 0
        var merged = 0
        defer {
            if imported > 0 { env.logger.info("shared links imported \(imported)") }
            if merged > 0 { env.logger.info("shared links merged \(merged)") }
        }
        for handoff in handoffs {
            let entries: [LinkEntry]
            do {
                entries = try ledger.entries()
            } catch {
                env.logger.info("link ledger cannot be read yet")
                return
            }
            let step = ShareImport.decide(handoff, entries: entries, busy: Set(tasks.keys),
                                          madeLinks: made, settings: settings)
            switch step {
            case .wait:
                break
            case .add(let entry):
                do {
                    try ledger.add(entry)
                    imported += 1
                } catch LinkLedgerError.alreadyListed {
                    merged += 1
                } catch {
                    return
                }
                inbox.discard(id: handoff.id)
            case .adopt(let entryID, let job):
                do {
                    try ledger.update(id: entryID) { $0.job = job }
                } catch LinkLedgerError.entryGone {
                    continue
                } catch {
                    return
                }
                held[entryID] = nil
                statusMap[entryID] = nil
                merged += 1
                inbox.discard(id: handoff.id)
            case .drop(let deleteJob):
                if let deleteJob { await discard(deleteJob) }
                merged += 1
                inbox.discard(id: handoff.id)
            }
        }
    }

    private static func defaultStatus(_ entry: LinkEntry) -> LinkStatus {
        switch entry.job.phase {
        case .submitting: return .sending
        case .waiting, .done, .deleting: return .waiting
        case .failed: return .failed(entry.job.failure.map { LinkProblem($0) } ?? .unexpected)
        }
    }

    // MARK: Tasks

    private func spawnPoll(_ id: String, client: EarmarkClient) {
        let token = UUID()
        taskTokens[id] = token
        tasks[id] = Task { [self] in
            await self.poll(id: id, client: client)
            self.endTask(id, token)
        }
    }

    private func endTask(_ id: String, _ token: UUID) {
        if taskTokens[id] == token {
            tasks[id] = nil
            taskTokens[id] = nil
        }
    }

    // MARK: Following a job

    private func poll(id: String, client: EarmarkClient) async {
        guard let entries = try? ledger.entries(), let entry = entries.first(where: { $0.id == id }) else { return }
        let runner = JobRunner(spec: entry.spec, client: client, clock: env.clock,
                               store: ledger.store(for: id), policy: env.policy)
        let (stream, continuation) = AsyncStream.makeStream(of: JobProgress.self)
        let consumer = Task { [self] in
            var sawSubmitting = false
            var warmed = false
            for await progress in stream {
                if progress.retrying != nil { continue }
                switch progress.phase {
                case .submitting:
                    sawSubmitting = true
                    await self.setStatus(id, .sending)
                case .waiting:
                    if sawSubmitting && !warmed {
                        warmed = true
                        self.sent()
                    }
                    switch progress.status {
                    case .running?, .done?: await self.setStatus(id, .transcribing)
                    default: await self.setStatus(id, .waiting)
                    }
                case .done:
                    await self.setStatus(id, .transcribing)
                case .deleting, .failed:
                    break
                }
            }
        }
        let outcome: Result<JobOutcome<LinkResult>, any Error>
        do {
            outcome = .success(try await runner.run(progress: { continuation.yield($0) }))
        } catch {
            outcome = .failure(error)
        }
        continuation.finish()
        await consumer.value

        switch outcome {
        case .failure(let error):
            await handle(error, id: id, entry: entry)
        case .success(.cleanedUp):
            statusMap[id] = nil
            held[id] = nil
            await publishRows()
        case .success(.failed(let failure, _)):
            env.logger.info(failure.reason == .refused ? "link refused" : "link failed")
            await setStatus(id, .failed(LinkProblem(failure)))
        case .success(.finished(let result, let state)):
            await finished(id: id, result: result, state: state, runner: runner)
        }
    }

    private func sent() {
        env.logger.info("link sent")
        env.warmSummaryModel(.submit)
    }

    private func handle(_ error: any Error, id: String, entry: LinkEntry) async {
        if error is CancellationError { return }
        if error is LinksUnsupportedError {
            env.logger.info("links unsupported by earmark")
            let detail = LinksUnsupportedError.message
            do {
                try ledger.update(id: id) { current in
                    current.job = JobState(key: current.job.key, phase: .failed, startedAt: current.job.startedAt,
                                           resubmits: current.job.resubmits,
                                           failure: JobFailure(reason: .refused, detail: detail, status: nil))
                }
                await setStatus(id, .failed(.unsupported))
            } catch LinkLedgerError.entryGone {
                return
            } catch {
                await hold(id, .failed(.couldNotSave))
            }
            return
        }
        if let error = error as? EarmarkError {
            if error.isTokenRejection {
                await hold(id, .waitingForEarmark(.tokenRejected))
            } else if JobRunner<LinkJob>.isTransient(error) {
                await hold(id, .waitingForEarmark(.unreachable))
            } else {
                await hold(id, .failed(.earmarkError(status: error.status, detail: error.detail)))
            }
            return
        }
        if let error = error as? LinkLedgerError {
            switch error {
            case .entryGone:
                return
            case .duplicateJob:
                env.logger.info("link merged with another")
                statusMap[id] = nil
                held[id] = nil
                await publishRows()
            case .unreadable, .alreadyListed:
                await hold(id, .failed(.couldNotSave))
            }
            return
        }
        if error is EarmarkRequestError {
            await hold(id, .failed(.unknownLanguage))
            return
        }
        await hold(id, .failed(.unexpected))
    }

    private func finished(id: String, result: LinkResult, state: JobState,
                          runner: JobRunner<LinkJob>) async {
        guard let name = await makeMeeting(id: id, result: result) else {
            await hold(id, .failed(.couldNotSave))
            return
        }
        do {
            if case .failed = try await runner.finish(state) {
                env.logger.error("could not delete the finished link job on earmark")
            }
        } catch {
            env.logger.error("could not delete the finished link job on earmark")
        }
        await env.filesChanged(name)
        held[id] = nil
        statusMap[id] = nil
        await publishRows()
        await env.notify(LinkReadyNotice(requestKey: state.key))
        // After the notice, so the warm request never delays it.
        env.warmSummaryModel(.transcript)
    }

    /// The folder name of the meeting, made (or found made). nil when it could not be.
    /// The order matters (DESIGN 4.17): the folder name is saved in the ledger before
    /// the rename, so a kill at any point makes one meeting.
    private func makeMeeting(id: String, result: LinkResult) async -> String? {
        guard let entry = (try? ledger.entries())?.first(where: { $0.id == id }) else { return nil }
        let title = LinkTitle.title(result.job.title, link: entry.link)
        let madeAt = LinkEntry.wholeSeconds(env.clock.now())
        if let name = entry.folder, LinkMeeting.isMade(name: name, link: entry.link, root: env.root) {
            env.logger.info("link meeting made")
            return name
        }
        let settings = await env.settings()
        let record = MeetingRecord.newLink(
            title: title, link: entry.link, source: LinkMeeting.safeSource(result.job.source),
            context: entry.context ?? RecordingChoices.phoneStart(settings), addedAt: entry.addedAt,
            madeAt: madeAt, durationSeconds: result.job.durationSeconds ?? result.transcript.durationSeconds,
            timeZone: env.timeZone)
        let document = LinkMeeting.transcript(
            title: record.title ?? title, result: result, requestedLanguage: entry.language,
            generatedAt: MeetingTime.isoSeconds(madeAt, timeZone: env.timeZone))
        let protect = env.protectFolder
        for _ in 1...99 {
            do {
                let name = try LinkMeeting.freeName(in: env.root, addedAt: entry.addedAt, title: title,
                                                    timeZone: env.timeZone)
                try ledger.update(id: id) { $0.folder = name }
                _ = try LinkMeeting.write(id: id, name: name, record: record, transcript: document,
                                          root: env.root, protect: protect)
                env.logger.info("link meeting made")
                return name
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                break
            }
        }
        env.logger.error("link meeting could not be made")
        return nil
    }

    // MARK: Helpers

    private func discard(_ jobID: JobID) async {
        guard let client = await env.makeClient() else {
            try? await env.deletions?.add([jobID])
            return
        }
        guard let deletions = env.deletions else {
            _ = try? await client.deleteJob(jobID)
            return
        }
        try? await deletions.add([jobID])
        _ = await deletions.drain(using: client)
    }

    private func setStatus(_ id: String, _ status: LinkStatus) async {
        if statusMap[id] == status { return }
        statusMap[id] = status
        await publishRows()
    }

    /// Keeps a failure or a wait in memory and shows it.
    private func hold(_ id: String, _ status: LinkStatus) async {
        held[id] = status
        await setStatus(id, status)
    }

    private func publishRows() async {
        await env.rowsChanged(rows())
    }
}
