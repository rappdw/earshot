import Foundation

/// One row of the Mac's transcription list.
public struct MacTranscriptionItem: Sendable, Equatable, Identifiable {
    /// "business/<folder>", "personal/<folder>" or "<folder>"; in a folder the
    /// user chose, "business@<id>/<folder>" (MacMeetingsLocation).
    public let id: String
    /// LibraryEntry.title, else the folder name. User text; show verbatim.
    public let title: String
    public let startedAt: Date?
    public let status: TranscriptionStatus
    /// ChannelSkipNotice messages of the stored transcript, only when status is .done; else [].
    public let notices: [String]

    public init(id: String, title: String, startedAt: Date?, status: TranscriptionStatus, notices: [String]) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.status = status
        self.notices = notices
    }

    public static func key(for entry: LibraryEntry) -> String {
        MacMeetingsLocation.key(for: entry)
    }

    /// startedAt descending (nil last), then id descending.
    public static func newestFirst(_ a: Self, _ b: Self) -> Bool {
        switch (a.startedAt, b.startedAt) {
        case let (x?, y?) where x != y: return x > y
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        return a.id.unicodeScalars.lexicographicallyPrecedes(b.id.unicodeScalars) { $0.value > $1.value }
    }

    /// The first `limit` of the items sorted newestFirst.
    public static func menuItems(_ items: [Self], limit: Int = 3) -> [Self] {
        Array(items.sorted(by: newestFirst).prefix(max(0, limit)))
    }
}

/// Points in a transcript write where a test can make something else happen.
public enum MacTranscriptWriteStep: Sendable {
    /// After the check for an existing transcript, before transcript.json is published.
    case beforeJSON
    /// After transcript.json is published, before transcript.md.
    case betweenFiles
    /// While removing the app's own transcript.json: after it was renamed away, before it is checked.
    case discarding
    /// Transcribe Again: after the earlier transcript is kept and the summary
    /// is recorded, before transcript.json is replaced.
    case beforeReplace
}

public struct MacTranscriberEnvironment: Sendable {
    /// The layout as the app holds it now (no re-resolve); nil when the meetings folder is unavailable.
    public var layout: @Sendable () async -> MeetingsLayout?
    /// <Application Support>/Transcription/Uploads
    public var stagingDirectory: URL
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    /// nil when no server or no token is stored. Its transport is the app's TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public var settings: @Sendable () async -> EarshotSettings
    public var notify: @Sendable (TranscriptReadyNotice) async -> Void
    /// A row changed; status .notNeeded means the row is gone.
    public var itemChanged: @Sendable (MacTranscriptionItem) async -> Void
    public var deletions: EarmarkDeletionQueue
    /// Called at each MacTranscriptWriteStep; nil in the app. For tests.
    public var writeHook: (@Sendable (MacTranscriptWriteStep) -> Void)?
    /// Replaces link(2) when a transcript is published; nil in the app. For tests.
    public var linkFile: (@Sendable (String, String) -> Int32)?
    /// Converts the audio of meetings the Mac did not record before upload (DESIGN 4.3).
    public var converter: any UploadAudioConverting
    /// Decodes the two call files for the mix and the labels (DESIGN 4.3, 4.11).
    public var callAudio: any CallAudioReading
    /// Asks for the summary model to be warmed (step 24q). Must return at once;
    /// the transcriber never waits for the call. Default: nothing.
    public var warmSummaryModel: @Sendable (SummaryWarmTrigger) -> Void

    /// The meetings folder with the standard business/ and personal/ only.
    public init(root: @escaping @Sendable () async -> URL?, stagingDirectory: URL, clock: any Clock,
                timeZone: TimeZone, policy: JobRunnerPolicy = JobRunnerPolicy(), logger: AppLogger,
                makeClient: @escaping @Sendable () async -> EarmarkClient?,
                settings: @escaping @Sendable () async -> EarshotSettings,
                notify: @escaping @Sendable (TranscriptReadyNotice) async -> Void,
                itemChanged: @escaping @Sendable (MacTranscriptionItem) async -> Void,
                deletions: EarmarkDeletionQueue,
                writeHook: (@Sendable (MacTranscriptWriteStep) -> Void)? = nil,
                linkFile: (@Sendable (String, String) -> Int32)? = nil,
                converter: any UploadAudioConverting = NoUploadConverter(),
                callAudio: any CallAudioReading = NoCallAudioReader(),
                warmSummaryModel: @escaping @Sendable (SummaryWarmTrigger) -> Void = { _ in }) {
        self.init(layout: { await root().map(MeetingsLayout.standard) }, stagingDirectory: stagingDirectory,
                  clock: clock, timeZone: timeZone, policy: policy, logger: logger, makeClient: makeClient,
                  settings: settings, notify: notify, itemChanged: itemChanged, deletions: deletions,
                  writeHook: writeHook, linkFile: linkFile, converter: converter, callAudio: callAudio,
                  warmSummaryModel: warmSummaryModel)
    }

    public init(layout: @escaping @Sendable () async -> MeetingsLayout?, stagingDirectory: URL, clock: any Clock,
                timeZone: TimeZone, policy: JobRunnerPolicy = JobRunnerPolicy(), logger: AppLogger,
                makeClient: @escaping @Sendable () async -> EarmarkClient?,
                settings: @escaping @Sendable () async -> EarshotSettings,
                notify: @escaping @Sendable (TranscriptReadyNotice) async -> Void,
                itemChanged: @escaping @Sendable (MacTranscriptionItem) async -> Void,
                deletions: EarmarkDeletionQueue,
                writeHook: (@Sendable (MacTranscriptWriteStep) -> Void)? = nil,
                linkFile: (@Sendable (String, String) -> Int32)? = nil,
                converter: any UploadAudioConverting = NoUploadConverter(),
                callAudio: any CallAudioReading = NoCallAudioReader(),
                warmSummaryModel: @escaping @Sendable (SummaryWarmTrigger) -> Void = { _ in }) {
        self.warmSummaryModel = warmSummaryModel
        self.converter = converter
        self.callAudio = callAudio
        self.linkFile = linkFile
        self.writeHook = writeHook
        self.layout = layout
        self.stagingDirectory = stagingDirectory
        self.clock = clock
        self.timeZone = timeZone
        self.policy = policy
        self.logger = logger
        self.makeClient = makeClient
        self.settings = settings
        self.notify = notify
        self.itemChanged = itemChanged
        self.deletions = deletions
    }
}

/// Sends the Mac app's own recordings to earmark and writes the transcripts.
/// Every decision is here so `swift test` reaches it; the app only wires it
/// (DESIGN 4.11). Uploads are foreground: the Mac app is never suspended.
public actor MacTranscriber {
    /// Seconds between retry passes while earmark is unreachable.
    public static let retryInterval: TimeInterval = 300
    /// Transcribe Again jobs that run at once (DESIGN 4.16).
    public static let transcribeAgainLimit = 1

    private struct Job: Sendable {
        let id: String
        let folder: MeetingFolder
        let route: MacTranscriptionRoute
        let settings: EarshotSettings
        let startOver: Bool
        /// A meeting the Mac did not record: its audio is converted for upload.
        let converts: Bool
        /// Transcribe Again: the result replaces the transcript that is there.
        let replaces: Bool
    }

    private struct EntryInfo {
        let title: String
        let startedAt: Date?
    }

    private let env: MacTranscriberEnvironment
    private var rows: [String: MacTranscriptionItem] = [:]
    private var info: [String: EntryInfo] = [:]
    /// In-memory failures and waits; a relaunch forgets them.
    private var held: [String: TranscriptionStatus] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    /// Meetings with a running Transcribe Again job.
    private var againTasks: Set<String> = []
    private var taskTokens: [String: UUID] = [:]
    private var drainTask: Task<Void, Never>?
    private var drainToken: UUID?
    private var lastJobID: [String: JobID] = [:]
    private var passRunning = false
    private var rerun = false
    private var pendingRetries: Set<String> = []
    /// Meetings a delete holds: no pass starts a job for them.
    private var reserved: Set<String> = []
    /// Non-Mac meetings the user asked to transcribe in this process.
    private var requested: Set<String> = []

    public init(environment: MacTranscriberEnvironment) {
        env = environment
    }

    // MARK: Public

    /// One pass. Returns once jobs are spawned, not when they finish. Passes
    /// never overlap: a call during a pass makes the pass run once more.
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

    /// Clears the row's held status and runs a pass with a retry for it.
    public func retry(id: String) async {
        held[id] = nil
        pendingRetries.insert(id)
        await runPass()
    }

    /// Takes the meeting: the next passes treat it as one of the app's own
    /// (converting its audio), and a saved failure starts over.
    public func transcribe(id: String) async {
        requested.insert(id)
        held[id] = nil
        pendingRetries.insert(id)
        await runPass()
    }

    /// Drops the request for `id`. A no-op when absent.
    public func withdraw(id: String) {
        requested.remove(id)
    }

    /// Whether `id` is taken in this process. For tests.
    public func isRequested(id: String) -> Bool { requested.contains(id) }

    /// False when a job or finish task runs for `id`; else marks it reserved
    /// (passes leave it alone) and returns true. Idempotent while reserved.
    /// One actor call, so no job can start between the check and the mark.
    public func reserveForDeletion(id: String) -> Bool {
        if tasks[id] != nil { return false }
        reserved.insert(id)
        return true
    }

    /// Removes the reservation. A no-op when there is none.
    public func endReservation(id: String) {
        reserved.remove(id)
    }

    /// The meeting `old` now lives at `new`. Moves the in-process request
    /// (requested), the pending retry and the held status to `new`, drops
    /// info[old], and shows `old`'s row as gone (itemChanged with .notNeeded)
    /// when there was one. The next pass makes `new`'s row. The caller holds
    /// reservations on both keys.
    public func moved(from old: String, to new: String) async {
        if requested.remove(old) != nil { requested.insert(new) }
        if pendingRetries.remove(old) != nil { pendingRetries.insert(new) }
        if let status = held.removeValue(forKey: old) { held[new] = status }
        if let jobID = lastJobID.removeValue(forKey: old) { lastJobID[new] = jobID }
        info[old] = nil
        await setStatus(old, .notNeeded)
    }

    /// The current rows, newest first.
    public func items() -> [MacTranscriptionItem] {
        rows.values.sorted(by: MacTranscriptionItem.newestFirst)
    }

    /// True while any job, finish or drain task runs.
    public var hasWork: Bool { !tasks.isEmpty || drainTask != nil }

    /// True when some row is held .waitingForEarmark(.unreachable).
    public var wantsRetryPass: Bool {
        held.values.contains { $0 == .waitingForEarmark(.unreachable) }
    }

    /// Awaits every task spawned so far, and those they spawn, until none is left.
    public func waitForIdle() async {
        while true {
            var pending = Array(tasks.values)
            if let drainTask { pending.append(drainTask) }
            if pending.isEmpty { return }
            for task in pending { await task.value }
        }
    }

    // MARK: Pass

    private func performPass(retrying: Set<String>) async {
        guard let client = await env.makeClient() else { return }
        guard let layout = await env.layout(), Self.isDirectory(layout.meetingsFolder) else { return }
        let settings = await env.settings()
        if tasks.isEmpty { sweepStaging() }
        startDrain(client)

        let scan: LibraryScan
        do {
            scan = try MeetingLibrary(layout: layout, timeZone: env.timeZone).scan()
        } catch {
            return
        }
        var seen = Set<String>()
        for entry in scan.entries {
            let id = MacTranscriptionItem.key(for: entry)
            let record = (try? entry.folder.readRecord()) ?? nil
            let isInPerson: Bool
            let converts: Bool
            if let record, record.profile == MacRecorder.profile {
                isInPerson = record.isInPerson
                converts = false
            } else {
                // Not the app's own recording: left alone unless the user took it.
                if LibraryPending.isStillRecording(entry, now: env.clock.now(), recording: []) { continue }
                isInPerson = record?.isInPerson ?? false
                guard isTaken(entry, id: id, isInPerson: isInPerson, userName: settings.userName) else { continue }
                if entry.hasTranscript, !entry.folder.isTranscribeAgainRequested, tasks[id] == nil {
                    requested.remove(id)
                }
                converts = true
            }
            seen.insert(id)
            if reserved.contains(id) { continue }
            info[id] = EntryInfo(title: entry.title ?? entry.folder.name, startedAt: entry.startedAt)
            await process(entry, id: id, isInPerson: isInPerson, converts: converts, settings: settings,
                          client: client, retryRequested: retrying.contains(id))
        }
        // A reserved meeting may be mid-move: its request and held status wait
        // for moved(from:to:) to carry them to the new key.
        requested.formIntersection(seen.union(reserved))
        for id in Array(rows.keys) where !seen.contains(id) {
            if !reserved.contains(id) { held[id] = nil }
            await setStatus(id, .notNeeded)
        }
        for id in Array(held.keys) where !seen.contains(id) && !reserved.contains(id) { held[id] = nil }
    }

    /// A non-Mac meeting is taken when the user asked for it in this process,
    /// or the route's slot holds a state the app wrote (it has started_at).
    private func isTaken(_ entry: LibraryEntry, id: String, isInPerson: Bool, userName: String?) -> Bool {
        if entry.folder.isTranscribeAgainRequested { return true }
        if requested.contains(id) { return true }
        guard entry.hasTranscriptionJob else { return false }
        let route = MacTranscriptionRoute.choose(folder: entry.folder, isInPerson: isInPerson, userName: userName)
        guard let slot = route.slotName, let saved = Self.savedState(entry.folder, slot: slot) else { return false }
        return saved.startedAt != nil
    }

    private func process(_ entry: LibraryEntry, id: String, isInPerson: Bool, converts: Bool,
                         settings: EarshotSettings, client: EarmarkClient, retryRequested: Bool) async {
        let folder = entry.folder
        let route = MacTranscriptionRoute.choose(folder: folder, isInPerson: isInPerson, userName: settings.userName)
        let saved = route.slotName.flatMap { Self.savedState(folder, slot: $0) }

        // Transcribe Again (DESIGN 4.16): a request finished before a quit is settled here.
        if tasks[id] == nil, folder.isTranscribeAgainRequested { settleRequest(folder) }
        var replaces = folder.isTranscribeAgainRequested && entry.hasTranscript
        if replaces, case .call = route {
            // A call: sent through the mix route like a pending call.
        } else if replaces {
            try? folder.clearTranscribeAgain()
            env.logger.info("a transcribe-again request was dropped")
            replaces = false
        }
        let effectiveHasTranscript = entry.hasTranscript && !replaces

        var currentKey: Result<String, TranscriptionProblem>?
        if !effectiveHasTranscript, route != .none {
            do {
                currentKey = .success(try requestKey(for: route, settings: settings))
            } catch let error as EarmarkRequestError {
                currentKey = .failure(PhoneTranscriber.problem(for: error))
            } catch {
                currentKey = .failure(.unexpected)
            }
        }
        let facts = MeetingTranscriptionFacts(
            isUnfinished: RecordingFinisher.isUnfinished(folder), hasTranscript: effectiveHasTranscript,
            isIgnored: entry.isIgnored && !replaces, audioBytes: route.audioBytes, saved: saved,
            currentKey: currentKey, uploadInFlight: false, isBusy: tasks[id] != nil, held: held[id],
            retryRequested: retryRequested)

        switch TranscriptionPlan.decide(facts) {
        case .leave:
            return
        case .show(.done):
            if rows[id] != nil { await setStatus(id, .done) }
        case .show(let status):
            await setStatus(id, status)
        case .upload(let startOver):
            if await deferAgain(id, replaces: replaces, retryRequested: retryRequested) { return }
            await start(Job(id: id, folder: folder, route: route, settings: settings, startOver: startOver,
                            converts: converts, replaces: replaces),
                        saved: saved, currentKey: currentKey, client: client, showUploading: true)
        case .poll, .awaitUpload:
            if await deferAgain(id, replaces: replaces, retryRequested: retryRequested) { return }
            await start(Job(id: id, folder: folder, route: route, settings: settings, startOver: false,
                            converts: converts, replaces: replaces),
                        saved: saved, currentKey: currentKey, client: client, showUploading: false)
        case .finish(let state):
            held[id] = nil
            await setStatus(id, .done, notices: Self.storedNotices(folder))
            spawnFinish(Job(id: id, folder: folder, route: route, settings: settings, startOver: false,
                            converts: converts, replaces: false),
                        state: state, client: client)
        }
    }

    /// Settles a Transcribe Again request (DESIGN 4.16) and logs what it did.
    private func settleRequest(_ folder: MeetingFolder) {
        switch folder.settleTranscribeAgain() {
        case .finished(repairedMarkdown: true): env.logger.info("transcript.md rewritten after transcribing again")
        case .couldNotClear: env.logger.error("could not clear a transcribe-again request")
        default: break
        }
    }

    /// True when a Transcribe Again job for another meeting runs: this one shows
    /// Waiting, and a Retry for it is kept for the next pass.
    private func deferAgain(_ id: String, replaces: Bool, retryRequested: Bool) async -> Bool {
        guard replaces, againTasks.subtracting([id]).count >= Self.transcribeAgainLimit else { return false }
        if retryRequested { pendingRetries.insert(id) }
        await setStatus(id, .waiting)
        return true
    }

    private func requestKey(for route: MacTranscriptionRoute, settings: EarshotSettings) throws -> String {
        switch route {
        case .call(let near, let far):
            return try MixCallJob(near: near, far: far, options: Self.callOptions(settings),
                                  stagingDirectory: env.stagingDirectory, reader: env.callAudio).requestKey()
        case .single(_, let audio, _):
            return try TranscriptionJob(audio: audio, options: Self.transcriptionOptions(settings),
                                        stagingDirectory: env.stagingDirectory).requestKey()
        case .none:
            throw EarmarkRequestError.fileMissing(field: "file")
        }
    }

    /// The cleanup for a changed key, the row's status, and the job task.
    private func start(_ job: Job, saved: JobState?, currentKey: Result<String, TranscriptionProblem>?,
                       client: EarmarkClient, showUploading: Bool) async {
        held[job.id] = nil
        if showUploading { await setStatus(job.id, .uploading(percent: nil)) }
        if let saved, let oldID = saved.jobID, case .success(let key)? = currentKey, saved.key != key {
            try? await env.deletions.add([oldID])
        }
        // The awaits above can let a delete reserve this meeting: nothing may
        // suspend between this check and the spawn.
        if reserved.contains(job.id) { return }
        switch job.route {
        case .call(let near, let far):
            let spec = MixCallJob(near: near, far: far, options: Self.callOptions(job.settings),
                                  stagingDirectory: env.stagingDirectory, reader: env.callAudio,
                                  converter: job.converts ? env.converter : nil)
            let runner = makeRunner(spec, job: job, client: client)
            spawn(job.id, replaces: job.replaces) { [self] in await self.runJob(runner, job) }
        case .single(let channel, let audio, _):
            if job.converts {
                let spec = ConvertingTranscriptionJob(
                    audio: audio, channel: channel, options: Self.transcriptionOptions(job.settings),
                    stagingDirectory: env.stagingDirectory, converter: env.converter)
                let runner = makeRunner(spec, job: job, client: client)
                spawn(job.id, replaces: job.replaces) { [self] in await self.runJob(runner, job) }
            } else {
                let spec = TranscriptionJob(audio: audio, options: Self.transcriptionOptions(job.settings),
                                            stagingDirectory: env.stagingDirectory)
                let runner = makeRunner(spec, job: job, client: client)
                spawn(job.id, replaces: job.replaces) { [self] in await self.runJob(runner, job) }
            }
        case .none:
            return
        }
        if showUploading { env.warmSummaryModel(.submit) }
    }

    private func spawnFinish(_ job: Job, state: JobState, client: EarmarkClient) {
        if reserved.contains(job.id) { return }
        switch job.route {
        case .call(let near, let far):
            let spec = MixCallJob(near: near, far: far, options: Self.callOptions(job.settings),
                                  stagingDirectory: env.stagingDirectory, reader: env.callAudio)
            let runner = makeRunner(spec, job: job, client: client)
            spawn(job.id) { [self] in
                await self.finishRemote(runner, state: state, job: job)
                return false
            }
        case .single(_, let audio, _):
            let spec = TranscriptionJob(audio: audio, options: Self.transcriptionOptions(job.settings),
                                        stagingDirectory: env.stagingDirectory)
            let runner = makeRunner(spec, job: job, client: client)
            spawn(job.id) { [self] in
                await self.finishRemote(runner, state: state, job: job)
                return false
            }
        case .none:
            return
        }
    }

    private func makeRunner<S: JobSpec>(_ spec: S, job: Job, client: EarmarkClient) -> JobRunner<S> {
        JobRunner(spec: spec, client: client, clock: env.clock,
                  store: MeetingJobStateFile(folder: job.folder.url,
                                             slot: .transcription(channel: job.route.slotName ?? "")),
                  policy: env.policy)
    }

    // MARK: Staging and the deletion queue

    /// Deletes every regular file directly in the staging folder. Called only
    /// when no job runs, so no body is in use.
    private func sweepStaging() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: env.stagingDirectory.path) else { return }
        for name in names {
            let url = env.stagingDirectory.appendingPathComponent(name)
            if Self.isFile(url) { try? fm.removeItem(at: url) }
        }
        UploadConversion.sweepLeftovers(in: env.stagingDirectory)
    }

    private func startDrain(_ client: EarmarkClient) {
        guard drainTask == nil else { return }
        let token = UUID()
        drainToken = token
        let deletions = env.deletions
        drainTask = Task { [self] in
            _ = await deletions.drain(using: client)
            self.endDrain(token)
        }
    }

    private func endDrain(_ token: UUID) {
        if drainToken == token {
            drainTask = nil
            drainToken = nil
        }
    }

    // MARK: Tasks

    private func spawn(_ id: String, replaces: Bool = false, _ work: @escaping @Sendable () async -> Bool) {
        let token = UUID()
        taskTokens[id] = token
        if replaces { againTasks.insert(id) }
        tasks[id] = Task { [self] in
            let again = await work()
            self.endTask(id, token)
            if again { await self.runPass() }
        }
    }

    private func endTask(_ id: String, _ token: UUID) {
        if taskTokens[id] == token {
            tasks[id] = nil
            taskTokens[id] = nil
            againTasks.remove(id)
        }
    }

    /// Runs the job to its result. True when a new pass should follow.
    private func runJob<S: JobSpec>(_ runner: JobRunner<S>, _ job: Job) async -> Bool
        where S.Output == EarmarkTranscript {
        let id = job.id
        let (stream, continuation) = AsyncStream.makeStream(of: JobProgress.self)
        let consumer = Task { [self] in
            for await progress in stream { await self.applyProgress(progress, to: id) }
        }
        let outcome: Result<JobOutcome<EarmarkTranscript>, any Error>
        do {
            outcome = .success(try await runner.run(startOver: job.startOver, progress: { continuation.yield($0) }))
        } catch {
            outcome = .failure(error)
        }
        continuation.finish()
        await consumer.value

        let again = await conclude(outcome, runner: runner, job: job)

        if let jobID = lastJobID[id], !Self.isDirectory(job.folder.url) {
            try? await env.deletions.add([jobID])
            env.logger.info("a job's meeting is gone; queued its deletion")
        }
        lastJobID[id] = nil
        // A Transcribe Again job that ended starts the next one, unless earmark is unreachable.
        var waitingForEarmark = false
        if case .waitingForEarmark? = held[id] { waitingForEarmark = true }
        return again || (job.replaces && !waitingForEarmark)
    }

    private func conclude<S: JobSpec>(_ outcome: Result<JobOutcome<EarmarkTranscript>, any Error>,
                                      runner: JobRunner<S>, job: Job) async -> Bool
        where S.Output == EarmarkTranscript {
        let id = job.id
        switch outcome {
        case .failure(let error):
            if let unsupported = error as? CallsUnsupportedError {
                await hold(id, .failed(.callsUnsupported(serverVersion: unsupported.serverVersion)))
            } else if let mix = error as? CallMixError {
                env.logger.error("building the call mix failed")
                await hold(id, .failed(Self.problem(for: mix)))
            } else if let conversion = error as? UploadConversionError {
                env.logger.error("conversion for upload failed")
                await hold(id, .failed(Self.problem(for: conversion)))
            } else if let status = PhoneTranscriber.classify(error) {
                await hold(id, status)
            }
            return false
        case .success(.cleanedUp):
            return true
        case .success(.failed(let failure, _)):
            guard failure.reason == .skipped else {
                await setStatus(id, .failed(TranscriptionProblem(failure)))
                return false
            }
            guard case .single(let channel, _, let speaker) = job.route else {
                // Held, so a later pass keeps this reason: the saved state alone reads as unexpected.
                await hold(id, .failed(.jobFailed(detail: failure.detail)))
                return false
            }
            let reason = (failure.detail.isEmpty || failure.detail == JobStatus.skipped.rawValue) ? nil : failure.detail
            let document = job.folder.makeTranscript(
                results: [ChannelResult(channel: channel, speaker: speaker, outcome: .skipped(reason: reason))],
                requestedLanguage: try? WhisperLanguage.normalize(job.settings.language),
                generatedAt: MeetingTime.isoSeconds(env.clock.now(), timeZone: env.timeZone))
            await storeDocument(document, ending: .skipped(channel: channel), runner: runner, job: job,
                                noticeKey: (try? runner.spec.requestKey()) ?? "skipped")
            return false
        case .success(.finished(let transcript, let state)):
            await storeResult(transcript, state: state, runner: runner, job: job)
            return false
        }
    }

    // MARK: Result

    private func storeResult<S: JobSpec>(_ transcript: EarmarkTranscript, state: JobState,
                                         runner: JobRunner<S>, job: Job) async {
        let folder = job.folder
        let generatedAt = MeetingTime.isoSeconds(env.clock.now(), timeZone: env.timeZone)
        let language = try? WhisperLanguage.normalize(job.settings.language)
        let document: TranscriptDocument
        switch job.route {
        case .call(let near, let far):
            let skipsAnalysis = transcript.channels?.near?.status == .skipped
                || transcript.channels?.far?.status == .skipped
            let reader = env.callAudio
            let userName = job.settings.userName
            env.logger.info("call labels started")
            // Decoding and labelling take seconds on a long call: off this actor and the main actor.
            let (labelled, analysed) = await Task.detached(priority: .utility) { () -> (TranscriptDocument, Bool) in
                let analysis = skipsAnalysis
                    ? CallAudioAnalysis.notAnalysed
                    : CallAudioAnalysis.analyse(microphone: near, callAudio: far, reader: reader)
                let document = folder.makeMixCallTranscript(transcript, analysis: analysis, userName: userName,
                                                            requestedLanguage: language, generatedAt: generatedAt)
                return (document, skipsAnalysis || analysis.local != nil || analysis.microphoneSilence != nil)
            }.value
            env.logger.info("call labels finished")
            if !analysed { env.logger.info("call audio could not be analysed") }
            document = labelled
        case .single(let channel, _, let speaker):
            document = folder.makeTranscript(
                results: [ChannelResult(channel: channel, speaker: speaker,
                                        outcome: .transcribed(transcript, jobLanguage: nil))],
                requestedLanguage: language, generatedAt: generatedAt)
        case .none:
            return
        }
        await storeDocument(document, ending: .finished(state), runner: runner, job: job, noticeKey: state.key)
    }

    private enum Ending {
        /// The job has a result to delete on earmark.
        case finished(JobState)
        /// The job was skipped: earmark already has nothing; the channel's saved state goes.
        case skipped(channel: MeetingChannel)
    }

    private enum Stored { case ours, existing, failed }

    /// The one place a transcript is written. Nothing already in the folder is
    /// replaced or removed: a transcript that is there, or appears while this
    /// runs, is kept, the job still ends, and no notice is posted.
    private func storeDocument<S: JobSpec>(_ document: TranscriptDocument, ending: Ending,
                                           runner: JobRunner<S>, job: Job, noticeKey: String) async {
        let id = job.id
        let folder = job.folder
        // Leftovers of a crash between writing a temporary file and publishing it.
        ExclusiveFile.sweepTemporaries(
            in: folder.url,
            names: [MeetingFolder.transcriptJSONFileName, MeetingFolder.transcriptMarkdownFileName],
            olderThan: env.clock.now().addingTimeInterval(-60))
        let stored = job.replaces ? replace(document, in: folder) : publish(document, in: folder)
        switch stored {
        case .failed:
            await hold(id, .failed(.couldNotSave))
        case .existing:
            env.logger.info("kept a transcript written meanwhile")
            if folder.isTranscribeAgainRequested { settleRequest(folder) }
            await end(ending, runner: runner, job: job, otherSlots: false)
            held[id] = nil
            await setStatus(id, .done, notices: Self.storedNotices(folder))
        case .ours:
            if folder.isTranscribeAgainRequested { settleRequest(folder) }
            if job.replaces { env.logger.info("transcript replaced from the mix") }
            await end(ending, runner: runner, job: job, otherSlots: true)
            held[id] = nil
            await setStatus(id, .done, notices: document.channelSkipNotices.map(\.message))
            // A Transcribe Again result posts no notice, so a backlog does not raise one per meeting.
            if !job.replaces { await env.notify(TranscriptReadyNotice(requestKey: noticeKey)) }
            if case .finished = ending { env.warmSummaryModel(.transcript) }
        }
    }

    private func end<S: JobSpec>(_ ending: Ending, runner: JobRunner<S>, job: Job, otherSlots: Bool) async {
        switch ending {
        case .finished(let state):
            if otherSlots { await removeOtherSlots(except: job.route.slotName, in: job.folder) }
            await finishRemote(runner, state: state, job: job)
        case .skipped(let channel):
            try? MeetingJobStateFile(folder: job.folder.url,
                                     slot: .transcription(channel: channel.rawValue)).clear()
        }
    }

    /// transcript.json, then transcript.md, each published without replacing a
    /// file. Only a transcript.json this call published, and that is still the
    /// same file, is removed when transcript.md then fails. The temporary that
    /// published transcript.json keeps its link until the write ends, so the
    /// file has two names while it may still be renamed or removed.
    private func publish(_ document: TranscriptDocument, in folder: MeetingFolder) -> Stored {
        let jsonURL = folder.fileURL(MeetingFolder.transcriptJSONFileName)
        let markdownURL = folder.fileURL(MeetingFolder.transcriptMarkdownFileName)
        if Self.isFile(jsonURL) { return .existing }
        env.writeHook?(.beforeJSON)
        let identity: ExclusiveFile.Identity
        var held: URL?
        defer { ExclusiveFile.release(held) }
        let jsonData = Data(document.jsonText().utf8)
        let linker: (String, String) -> Int32 = env.linkFile ?? { link($0, $1) }
        do {
            switch try ExclusiveFile.publish(jsonData, to: jsonURL, holding: true, linkFile: linker) {
            case .exists: return .existing
            case .published(let published, let viaRename, let link):
                identity = published
                held = link
                if viaRename { env.logger.info("exclusive link unavailable, using rename") }
            }
        } catch {
            return .failed
        }
        env.writeHook?(.betweenFiles)
        do {
            let markdown = Data(document.markdown(folderName: folder.name).utf8)
            switch try ExclusiveFile.publish(markdown, to: markdownURL, linkFile: linker) {
            case .exists: return .existing   // someone else wrote the md: keep it and our json
            case .published(_, let viaRename, _):
                if viaRename { env.logger.info("exclusive link unavailable, using rename") }
                return .ours
            }
        } catch {
            // A json without its md would read as finished; Retry fetches the result again.
            // Removed only if it is still the file, with the bytes, this call wrote.
            let hook = env.writeHook
            let result = ExclusiveFile.removeIfUnchanged(jsonURL, identity: identity, expected: jsonData,
                                                         held: held) {
                hook?(.discarding)
            }
            held = nil   // removeIfUnchanged released it
            if result == .keptHidden { env.logger.error("kept a transcript file the app did not write") }
            return .failed
        }
    }

    /// Transcribe Again (DESIGN 4.16): replaces transcript.json and transcript.md
    /// only once a kept copy holds their exact bytes. Synchronous, like `publish`.
    private func replace(_ document: TranscriptDocument, in folder: MeetingFolder) -> Stored {
        let jsonURL = folder.fileURL(MeetingFolder.transcriptJSONFileName)
        let markdownURL = folder.fileURL(MeetingFolder.transcriptMarkdownFileName)
        guard Self.isFile(jsonURL) else { return publish(document, in: folder) }
        guard let old = try? Data(contentsOf: jsonURL) else { return .failed }
        if let present = try? TranscriptDocument(data: old), present.isFromMix { return .existing }
        do { try folder.keepTranscript() } catch { return .failed }
        do { try folder.recordEarlierNotes() } catch { return .failed }
        env.writeHook?(.beforeReplace)
        guard let again = try? Data(contentsOf: jsonURL), again == old else { return .failed }
        do { try AtomicFile.write(document.jsonText(), to: jsonURL) } catch { return .failed }
        env.writeHook?(.betweenFiles)
        do { try AtomicFile.write(document.markdown(folderName: folder.name), to: markdownURL) } catch {
            return .failed
        }
        return .ours
    }

    /// Jobs another run left in other slots of .earmark.json: their ids go to
    /// the deletion queue, then the entries go. Never fatal.
    private func removeOtherSlots(except slot: String?, in folder: MeetingFolder) async {
        let slots: [String] = [MeetingJobStateFile.callChannel, MeetingJobStateFile.farChannel,
                     MeetingJobStateFile.nearChannel].filter { $0 != slot }
        var ids: [JobID] = []
        for name in slots {
            if let jobID = Self.savedState(folder, slot: name)?.jobID { ids.append(jobID) }
        }
        do {
            try await env.deletions.add(ids)
        } catch {
            env.logger.error("could not queue the deletion of other jobs")
            return
        }
        for name in slots {
            do {
                try MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: name)).clear()
            } catch {
                env.logger.error("could not clear another job's state")
            }
        }
    }

    /// DELETE of the job and clearing of the state. A failure is logged; a job
    /// that could not be deleted goes to the deletion queue.
    private func finishRemote<S: JobSpec>(_ runner: JobRunner<S>, state: JobState, job: Job) async {
        do {
            if case .failed = try await runner.finish(state) {
                env.logger.error("could not delete the finished job on earmark")
                if let jobID = state.jobID { try? await env.deletions.add([jobID]) }
            }
        } catch {
            env.logger.error("could not clear the finished job")
            if let jobID = state.jobID { try? await env.deletions.add([jobID]) }
        }
    }

    // MARK: Status

    /// The status a progress report gives; nil leaves the row as it is.
    static func status(for progress: JobProgress) -> TranscriptionStatus? {
        guard progress.retrying == nil else { return nil }
        switch progress.phase {
        case .submitting:
            return .uploading(percent: nil)
        case .waiting:
            switch progress.status {
            case .running?, .done?: return .transcribing
            default: return .waiting
            }
        case .done:
            return .transcribing
        case .deleting, .failed:
            return nil
        }
    }

    private func applyProgress(_ progress: JobProgress, to id: String) async {
        if let jobID = progress.jobID { lastJobID[id] = jobID }
        guard let status = Self.status(for: progress) else { return }
        await setStatus(id, status)
    }

    /// `notices` is kept when nil and the row stays done, else [] unless given.
    private func setStatus(_ id: String, _ status: TranscriptionStatus, notices: [String]? = nil) async {
        if status == .notNeeded {
            guard let old = rows.removeValue(forKey: id) else { return }
            info[id] = nil
            await env.itemChanged(MacTranscriptionItem(id: id, title: old.title, startedAt: old.startedAt,
                                                       status: .notNeeded, notices: []))
            return
        }
        let known = info[id]
        let current = rows[id]
        let kept = (status == .done && current?.status == .done) ? (current?.notices ?? []) : []
        let item = MacTranscriptionItem(
            id: id, title: known?.title ?? current?.title ?? id, startedAt: known?.startedAt ?? current?.startedAt,
            status: status, notices: status == .done ? (notices ?? kept) : [])
        if current == item { return }
        rows[id] = item
        await env.itemChanged(item)
    }

    /// Keeps a failure or a wait in memory and shows it.
    private func hold(_ id: String, _ status: TranscriptionStatus) async {
        held[id] = status
        await setStatus(id, status)
    }

    // MARK: Helpers

    private static func problem(for error: UploadConversionError) -> TranscriptionProblem {
        switch error {
        case .couldNotWrite: return .couldNotStage
        case .converterMissing: return .unexpected
        case .unreadableSource, .lengthMismatch: return .unreadableAudio
        }
    }

    private static func problem(for error: CallMixError) -> TranscriptionProblem {
        switch error {
        case .unreadableSource: return .unreadableAudio
        case .couldNotWrite: return .couldNotStage
        case .readerMissing: return .unexpected
        }
    }

    private static func callOptions(_ settings: EarshotSettings) -> CallOptions {
        CallOptions(initialPrompt: settings.glossary, language: settings.language, harmonize: false)
    }

    private static func transcriptionOptions(_ settings: EarshotSettings) -> TranscriptionOptions {
        TranscriptionOptions(initialPrompt: settings.glossary, language: settings.language)
    }

    private static func savedState(_ folder: MeetingFolder, slot: String) -> JobState? {
        (try? MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: slot)).load()) ?? nil
    }

    private static func storedNotices(_ folder: MeetingFolder) -> [String] {
        ((try? folder.readTranscript()) ?? nil)?.channelSkipNotices.map(\.message) ?? []
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
