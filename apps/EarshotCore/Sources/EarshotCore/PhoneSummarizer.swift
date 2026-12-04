import Foundation

public struct PhoneSummarizerEnvironment: Sendable {
    /// Finds the meetings folder and each meeting by key.
    public var locator: MeetingLocator
    /// True on the Mac: a pass resumes or finishes only a saved state an app
    /// wrote (it has `started_at`); a state the CLI wrote is left to the CLI.
    public var passResumesOnlyAppJobs: Bool
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    /// nil when no server or no token is stored. Its transport is a TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    /// Called with the meeting's key whenever its summary status changes.
    public var statusChanged: @Sendable (String, SummaryStatus) async -> Void
    /// Called with the meeting's key after notes.md was written.
    public var notesWritten: @Sendable (String) async -> Void

    /// The iPhone's: meetings are the folders of `root`, keyed by folder name.
    public init(root: URL, clock: any Clock, timeZone: TimeZone, policy: JobRunnerPolicy = JobRunnerPolicy(),
                logger: AppLogger,
                makeClient: @escaping @Sendable () async -> EarmarkClient?,
                statusChanged: @escaping @Sendable (String, SummaryStatus) async -> Void,
                notesWritten: @escaping @Sendable (String) async -> Void) {
        self.init(locator: .phone(root: root), passResumesOnlyAppJobs: false, clock: clock, timeZone: timeZone,
                  policy: policy, logger: logger, makeClient: makeClient, statusChanged: statusChanged,
                  notesWritten: notesWritten)
    }

    public init(locator: MeetingLocator, passResumesOnlyAppJobs: Bool, clock: any Clock, timeZone: TimeZone,
                policy: JobRunnerPolicy = JobRunnerPolicy(), logger: AppLogger,
                makeClient: @escaping @Sendable () async -> EarmarkClient?,
                statusChanged: @escaping @Sendable (String, SummaryStatus) async -> Void,
                notesWritten: @escaping @Sendable (String) async -> Void) {
        self.locator = locator
        self.passResumesOnlyAppJobs = passResumesOnlyAppJobs
        self.clock = clock
        self.timeZone = timeZone
        self.policy = policy
        self.logger = logger
        self.makeClient = makeClient
        self.statusChanged = statusChanged
        self.notesWritten = notesWritten
    }
}

/// Runs the summary jobs of a device's meetings, by key (the folder name on
/// the iPhone, `MacMeetingsLocation`'s key on the Mac). Only a tap submits one; a
/// pass resumes what the user started (DESIGN 4.9). Every decision is here so
/// `swift test` reaches it; the app only wires it.
public actor PhoneSummarizer {
    private let env: PhoneSummarizerEnvironment
    private var statusMap: [String: SummaryStatus] = [:]
    /// In-memory failures and waits; a relaunch forgets them.
    private var held: [String: SummaryStatus] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var taskTokens: [String: UUID] = [:]
    private var passRunning = false
    private var rerun = false
    /// Keys a move holds: no task starts for them and a pass leaves them alone.
    private var reserved: Set<String> = []

    public init(environment: PhoneSummarizerEnvironment) {
        env = environment
    }

    // MARK: Public

    /// The Summarize tap. Returns once the job's task is spawned or a status is shown.
    /// `folderName` is the meeting's key.
    public func summarize(folderName: String) async {
        if reserved.contains(folderName) {
            env.logger.info("summarize: the meeting is being moved")
            return
        }
        guard let root = await env.locator.root(), let folder = env.locator.folder(folderName, root) else {
            env.logger.info("summarize: no such meeting")
            return
        }
        held[folderName] = nil
        guard let client = await env.makeClient() else {
            await hold(folderName, .failed(.unexpected))
            return
        }
        let read = Self.readInput(folder)
        let facts = MeetingSummaryFacts(
            hasTranscript: Self.hasTranscript(folder), isBusy: tasks[folderName] != nil,
            saved: Self.savedState(folder), currentKey: read.key, held: nil, tapped: true)
        await act(SummaryPlan.decide(facts), key: folderName, folder: folder, client: client, input: read.input)
    }

    /// Resumes jobs the user started, finishes deleting states, shows saved
    /// failures. Never submits a summary nobody asked for.
    public func runPass() async {
        if passRunning {
            rerun = true
            return
        }
        passRunning = true
        repeat {
            rerun = false
            await performPass()
        } while rerun
        passRunning = false
    }

    /// Cancels and awaits the meeting's task (`folderName` is its key), then drops its held and shown
    /// status (statusChanged(name, .none) when one was shown). Touches no file.
    public func forget(folderName: String) async {
        let task = tasks[folderName]
        task?.cancel()
        await task?.value
        held[folderName] = nil
        await setStatus(folderName, .none)
    }

    /// False when a task runs for the key; else marks it reserved (true).
    /// Idempotent while reserved. While reserved, summarize(folderName:) logs
    /// and returns, and a pass skips the key.
    public func reserve(folderName: String) -> Bool {
        if tasks[folderName] != nil { return false }
        reserved.insert(folderName)
        return true
    }

    /// No-op without a reservation.
    public func endReservation(folderName: String) {
        reserved.remove(folderName)
    }

    /// Moves held[old] to held[new] and the shown status: statusChanged(old, .none)
    /// then statusChanged(new, status) when old showed one.
    public func moved(from old: String, to new: String) async {
        if let status = held.removeValue(forKey: old) { held[new] = status }
        guard let shown = statusMap.removeValue(forKey: old) else { return }
        await env.statusChanged(old, SummaryStatus.none)
        statusMap[new] = shown
        await env.statusChanged(new, shown)
    }

    /// The status of each folder that shows one.
    public func statuses() -> [String: SummaryStatus] { statusMap }

    /// True while any task is running.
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

    private func performPass() async {
        guard let client = await env.makeClient() else { return }
        guard let root = await env.locator.root() else { return }
        let scan: LibraryScan
        do {
            scan = try MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone: env.timeZone).scan()
        } catch {
            return
        }
        var handled = Set<String>()
        for entry in scan.entries {
            let name = env.locator.key(entry)
            if reserved.contains(name) {
                handled.insert(name)
                continue
            }
            guard entry.hasSummaryJob || held[name] != nil else { continue }
            let folder = entry.folder
            let saved = Self.savedState(folder)
            if env.passResumesOnlyAppJobs, let saved, saved.startedAt == nil, held[name] == nil { continue }
            handled.insert(name)
            var key: Result<String, SummaryProblem>?
            var input: String?
            if let phase = saved?.phase, phase == .submitting || phase == .waiting || phase == .done {
                let read = Self.readInput(folder)
                key = read.key
                input = read.input
            }
            let facts = MeetingSummaryFacts(
                hasTranscript: Self.hasTranscript(folder), isBusy: tasks[name] != nil, saved: saved,
                currentKey: key, held: held[name], tapped: false)
            await act(SummaryPlan.decide(facts), key: name, folder: folder, client: client, input: input)
        }
        for name in Array(statusMap.keys) where !handled.contains(name) && tasks[name] == nil && !reserved.contains(name) {
            held[name] = nil
            await setStatus(name, .none)
        }
    }

    // MARK: Acting

    private func act(_ step: SummaryStep, key name: String, folder: MeetingFolder, client: EarmarkClient,
                     input: String?) async {
        switch step {
        case .leave:
            return
        case .show(let status):
            if case .failed(let problem) = status {
                if case .earmark = problem {} else { held[name] = status }
            }
            await setStatus(name, status)
        case .run(let startOver):
            guard let input else {
                await hold(name, .failed(.unexpected))
                return
            }
            let runner = makeRunner(folder: folder, client: client, transcript: input)
            spawn(name) { [self] in await self.runJob(name: name, folder: folder, runner: runner, startOver: startOver) }
        case .finish(let state):
            let runner = makeRunner(folder: folder, client: client, transcript: "")
            spawn(name) { [self] in await self.finishOnly(name: name, runner: runner, state: state) }
        }
    }

    private func spawn(_ name: String, _ work: @escaping @Sendable () async -> Void) {
        let token = UUID()
        taskTokens[name] = token
        tasks[name] = Task { [self] in
            await work()
            self.endTask(name, token)
        }
    }

    private func endTask(_ name: String, _ token: UUID) {
        if taskTokens[name] == token {
            tasks[name] = nil
            taskTokens[name] = nil
        }
    }

    private func runJob(name: String, folder: MeetingFolder, runner: JobRunner<SummaryJob>, startOver: Bool) async {
        let (stream, continuation) = AsyncStream.makeStream(of: JobProgress.self)
        let consumer = Task { [self] in
            for await progress in stream { await self.applyProgress(progress, to: name) }
        }
        let outcome: Result<JobOutcome<EarmarkSummary>, any Error>
        do {
            outcome = .success(try await runner.run(startOver: startOver, progress: { continuation.yield($0) }))
        } catch {
            outcome = .failure(error)
        }
        continuation.finish()
        await consumer.value

        switch outcome {
        case .failure(let error):
            if let status = Self.classify(error) { await hold(name, status) }
        case .success(.cleanedUp):
            await setStatus(name, .none)
        case .success(.failed(let failure, _)):
            await setStatus(name, .failed(.earmark(failure.summaryFailure)))
        case .success(.finished(let summary, let state)):
            do {
                try folder.writeNotes(summary, generatedAt: MeetingTime.isoSeconds(env.clock.now(), timeZone: env.timeZone))
            } catch {
                await hold(name, .failed(.couldNotSave))
                return
            }
            do {
                if case .failed = try await runner.finish(state) {
                    env.logger.error("could not delete the finished summary job on earmark")
                }
            } catch {
                env.logger.error("could not clear the finished summary job")
            }
            held[name] = nil
            await setStatus(name, .none)
            await env.notesWritten(name)
        }
    }

    private func finishOnly(name: String, runner: JobRunner<SummaryJob>, state: JobState) async {
        do {
            if case .failed = try await runner.finish(state) {
                env.logger.error("could not delete the finished summary job on earmark")
            }
        } catch is CancellationError {
            return
        } catch {
            env.logger.error("could not clear the finished summary job")
        }
        held[name] = nil
        await setStatus(name, .none)
    }

    private func applyProgress(_ progress: JobProgress, to name: String) async {
        if let status = Self.status(for: progress) { await setStatus(name, status) }
    }

    // MARK: Pure helpers

    /// The status a progress report gives; nil leaves the status as it is.
    static func status(for progress: JobProgress) -> SummaryStatus? {
        if progress.retrying != nil { return nil }
        switch progress.phase {
        case .submitting:
            return .sending
        case .waiting:
            switch progress.status {
            case .running?, .done?: return .summarizing
            default: return .queued
            }
        case .done:
            return .summarizing
        case .deleting, .failed:
            return nil
        }
    }

    /// The status a thrown error gives; nil for a cancelled task.
    static func classify(_ error: any Error) -> SummaryStatus? {
        if error is CancellationError { return nil }
        if let error = error as? EarmarkError {
            if error.isTokenRejection { return .waitingForEarmark(.tokenRejected) }
            if JobRunner<SummaryJob>.isTransient(error) { return .waitingForEarmark(.unreachable) }
            let failure = SummaryFailure(submitError: error)
                ?? SummaryFailure(reason: .other, detail: error.detail)
            return .failed(.earmark(failure))
        }
        if let error = error as? EarmarkRequestError {
            if case .emptyTranscript = error { return .failed(.transcriptEmpty) }
            return .failed(.unexpected)
        }
        if error is JobRunnerError { return .failed(.unexpected) }
        return .failed(.couldNotSave)
    }

    // MARK: State

    private func setStatus(_ name: String, _ status: SummaryStatus) async {
        let current = statusMap[name] ?? SummaryStatus.none
        if current == status { return }
        statusMap[name] = status == .none ? nil : status
        await env.statusChanged(name, status)
    }

    /// Keeps a failure or a wait in memory and shows it.
    private func hold(_ name: String, _ status: SummaryStatus) async {
        held[name] = status
        await setStatus(name, status)
    }

    private func makeRunner(folder: MeetingFolder, client: EarmarkClient,
                            transcript: String) -> JobRunner<SummaryJob> {
        JobRunner(spec: SummaryJob(transcript: transcript, instructions: SummaryInstructions.default),
                  client: client, clock: env.clock,
                  store: MeetingJobStateFile(folder: folder.url, slot: .summary), policy: env.policy)
    }

    private static func savedState(_ folder: MeetingFolder) -> JobState? {
        try? MeetingJobStateFile(folder: folder.url, slot: .summary).load()
    }

    private static func hasTranscript(_ folder: MeetingFolder) -> Bool {
        isFile(folder.fileURL(MeetingFolder.transcriptJSONFileName))
            || isFile(folder.fileURL(MeetingFolder.transcriptMarkdownFileName))
    }

    /// The summary input and the request key it gives.
    private static func readInput(_ folder: MeetingFolder) -> (input: String?, key: Result<String, SummaryProblem>) {
        let input: String
        do {
            guard let text = try folder.summaryInput() else { return (nil, .failure(.transcriptUnreadable)) }
            input = text
        } catch {
            return (nil, .failure(.transcriptUnreadable))
        }
        do {
            return (input, .success(try SummaryJob(transcript: input).requestKey()))
        } catch let error as EarmarkRequestError {
            if case .emptyTranscript = error { return (input, .failure(.transcriptEmpty)) }
            return (input, .failure(.unexpected))
        } catch {
            return (input, .failure(.unexpected))
        }
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}
