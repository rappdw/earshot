import Foundation

/// The background session, as the transcriber needs it. The app's
/// BackgroundUploads conforms.
public protocol BackgroundUploading: Sendable {
    func start(_ upload: PreparedUpload, meeting: String, slot: String, now: Date) async throws -> UploadTicket
    func inFlightTickets() async -> [UploadTicket]
}

/// The local notification for a finished transcript. It names no meeting: it
/// shows on the lock screen.
public struct TranscriptReadyNotice: Sendable, Equatable {
    public static let title = "Transcript ready"
    public static let body = "A recording has been transcribed. Open \(AppName.display) to read it."
    public static let identifierPrefix = "earshot.transcript."

    /// identifierPrefix + the job's request key.
    public let identifier: String

    public init(requestKey: String) {
        identifier = Self.identifierPrefix + requestKey
    }
}

public struct PhoneTranscriberEnvironment: Sendable {
    /// <Application Support>/Meetings
    public var root: URL
    /// <Application Support>/Uploads
    public var stagingDirectory: URL
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    public var uploads: any BackgroundUploading
    /// nil when no server or no token is stored. Its transport is the app's TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public var settings: @Sendable () async -> EarshotSettings
    public var notify: @Sendable (TranscriptReadyNotice) async -> Void
    /// Called for a 401 to a background upload (answers that bypass the transport).
    public var tokenRejected: @Sendable () async -> Void
    /// Called with the folder name whenever a meeting's status changes.
    public var statusChanged: @Sendable (String, TranscriptionStatus) async -> Void
    /// Where the jobs of deleted meetings and superseded uploads wait for their
    /// DELETE. nil: one DELETE right away.
    public var deletions: EarmarkDeletionQueue?
    /// Called with the folder name after the transcriber has changed a meeting's
    /// files: once a transcript is stored and the job's state is finished or
    /// cleared.
    public var filesChanged: @Sendable (String) async -> Void
    /// Asks for the summary model to be warmed (step 24q). Must return at once;
    /// the transcriber never waits for the call. Default: nothing.
    public var warmSummaryModel: @Sendable (SummaryWarmTrigger) -> Void

    public init(root: URL, stagingDirectory: URL, clock: any Clock, timeZone: TimeZone,
                policy: JobRunnerPolicy = JobRunnerPolicy(), logger: AppLogger,
                uploads: any BackgroundUploading,
                makeClient: @escaping @Sendable () async -> EarmarkClient?,
                settings: @escaping @Sendable () async -> EarshotSettings,
                notify: @escaping @Sendable (TranscriptReadyNotice) async -> Void,
                tokenRejected: @escaping @Sendable () async -> Void,
                statusChanged: @escaping @Sendable (String, TranscriptionStatus) async -> Void,
                deletions: EarmarkDeletionQueue? = nil,
                filesChanged: @escaping @Sendable (String) async -> Void = { _ in },
                warmSummaryModel: @escaping @Sendable (SummaryWarmTrigger) -> Void = { _ in }) {
        self.root = root
        self.stagingDirectory = stagingDirectory
        self.clock = clock
        self.timeZone = timeZone
        self.policy = policy
        self.logger = logger
        self.uploads = uploads
        self.makeClient = makeClient
        self.settings = settings
        self.notify = notify
        self.tokenRejected = tokenRejected
        self.statusChanged = statusChanged
        self.deletions = deletions
        self.filesChanged = filesChanged
        self.warmSummaryModel = warmSummaryModel
    }
}

/// Uploads finished recordings through the background session, polls earmark
/// while the app runs, and writes the transcript. Every decision is here so
/// `swift test` reaches it; the app only wires it (DESIGN 4.8).
public actor PhoneTranscriber {
    public static let slot = MeetingJobStateFile.farChannel

    private let env: PhoneTranscriberEnvironment
    private var statusMap: [String: TranscriptionStatus] = [:]
    /// In-memory failures and waits; a relaunch forgets them.
    private var held: [String: TranscriptionStatus] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var taskTokens: [String: UUID] = [:]
    private var keyToFolder: [String: MeetingFolder] = [:]
    /// Request key -> the id of the upload this process started and has no answer for.
    private var awaited: [String: UUID] = [:]
    /// Ticket id -> staged body file name, for uploads started here without an answer yet.
    private var startedBodies: [UUID: String] = [:]
    private var lastPercent: [String: Int] = [:]
    private var passRunning = false
    private var rerun = false
    private var pendingRetries: Set<String> = []
    private let sentLog: UploadSentLog
    /// Ticket id -> first time every byte was sent. nil until first loaded from sentLog.
    private var sentAt: [UUID: Date]?
    /// Tickets whose answer this process has handled.
    private var answered: Set<UUID> = []
    private struct AnswerTimer {
        let key: String
        let token: UUID
        let task: Task<Void, Never>
    }
    /// Never part of `tasks`: a pending timer is not work (step 24m).
    private var answerTimers: [UUID: AnswerTimer] = [:]

    public init(environment: PhoneTranscriberEnvironment) {
        env = environment
        sentLog = UploadSentLog(fileURL: PhoneMeetingsLocation.uploadSentLog(root: environment.root))
    }

    // MARK: Public

    /// One pass over every meeting. Returns once uploads are started and
    /// polls are spawned, not when they finish.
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

    /// Clears the held problem for the folder and runs a pass with a retry for it.
    public func retry(folderName: String) async {
        held[folderName] = nil
        pendingRetries.insert(folderName)
        await runPass()
    }

    /// Stops the folder's poll and forgets what the transcriber holds for it:
    /// its held and shown status (statusChanged(name, .notNeeded) when one was
    /// shown), its key and its upload percent. Awaited uploads are left alone.
    /// Touches no file. A folder that still exists is picked up by the next pass.
    public func forget(folderName: String) async {
        let task = tasks[folderName]
        task?.cancel()
        await task?.value
        held[folderName] = nil
        for (id, timer) in answerTimers {
            if keyToFolder[timer.key]?.name == folderName { cancelTimer(id) }
        }
        for (key, folder) in keyToFolder where folder.name == folderName {
            keyToFolder[key] = nil
            lastPercent[key] = nil
        }
        if statusMap[folderName] != nil {
            statusMap[folderName] = nil
            await env.statusChanged(folderName, .notNeeded)
        }
    }

    /// The last status of each folder that has one.
    public func statuses() -> [String: TranscriptionStatus] { statusMap }

    /// True while any poll or finish task is running.
    public var hasWork: Bool { !tasks.isEmpty }

    /// Awaits every task spawned so far (and those they spawn) until none is left.
    public func waitForIdle() async {
        while true {
            let pending = Array(tasks.values)
            if pending.isEmpty { return }
            for task in pending { await task.value }
        }
    }

    /// Awaits every answer timer started so far (and those they start) until
    /// none is left. For tests; the app never calls it. Not part of hasWork or waitForIdle().
    public func waitForAnswerTimers() async {
        while true {
            let pending = answerTimers.values.map(\.task)
            if pending.isEmpty { return }
            for task in pending { await task.value }
        }
    }

    /// Byte progress of a background upload.
    public func uploadProgress(_ ticket: UploadTicket, sent: Int64, expected: Int64) async {
        if answered.contains(ticket.id) { return }
        guard let folder = keyToFolder[ticket.meeting],
              case .uploading = statusMap[folder.name] else { return }
        if expected > 0 && sent >= expected && sentTimes()[ticket.id] == nil {
            let whole = env.clock.now().timeIntervalSince1970.rounded(.down)
            sentAt?[ticket.id] = Date(timeIntervalSince1970: whole)
            saveSentTimes()
            armTimer(ticket.id, key: ticket.meeting)
        }
        let percent = UploadPercent.of(sent: sent, expected: expected)
        if percent == lastPercent[ticket.meeting] { return }
        lastPercent[ticket.meeting] = percent
        await setStatus(folder.name, .uploading(percent: percent))
    }

    /// A background upload's answer.
    public func uploadFinished(_ ticket: UploadTicket, result: UploadResult) async {
        let key = ticket.meeting
        startedBodies[ticket.id] = nil
        answered.insert(ticket.id)
        cancelTimer(ticket.id)
        if sentTimes()[ticket.id] != nil {
            sentAt?[ticket.id] = nil
            saveSentTimes()
        }
        guard let client = await env.makeClient() else {
            if awaited[key] == ticket.id { awaited[key] = nil }
            env.logger.info("upload answer dropped: not set up")
            return
        }
        var acceptedJob: AcceptedJob?
        if case .response(let response) = result { acceptedJob = try? client.acceptedJob(from: response) }

        guard let folder = folder(forKey: key) else {
            if awaited[key] == ticket.id { awaited[key] = nil }
            if let acceptedJob { await discard(acceptedJob.jobID, using: client) }
            env.logger.info("upload answer for no meeting")
            return
        }
        if let current = awaited[key], current != ticket.id, acceptedJob == nil {
            return   // a stale answer, such as a cancel delivered after a new upload started
        }
        awaited[key] = nil
        keyToFolder[key] = folder
        let name = folder.name

        let settings = await env.settings()
        let runner = makeRunner(folder: folder, client: client, settings: settings)
        let record: UploadRecord
        do {
            record = try runner.recordUpload(result)
        } catch {
            await hold(name, .failed(.couldNotSave))
            return
        }
        switch record {
        case .accepted:
            held[name] = nil
            await setStatus(name, .waiting)
            if tasks[name] == nil {
                spawn(name) { [self] in await self.poll(folder: folder, runner: runner, settings: settings) }
            }
        case .refused(let failure):
            await setStatus(name, .failed(TranscriptionProblem(failure)))
        case .notAccepted(let error):
            if error.isTokenRejection {
                await hold(name, .waitingForEarmark(.tokenRejected))
                await env.tokenRejected()
            } else if JobRunner<TranscriptionJob>.isTransient(error) {
                await hold(name, .waitingForEarmark(.unreachable))
            } else {
                await hold(name, .failed(.earmarkError(status: error.status, detail: error.detail)))
            }
        case .superseded(let orphan):
            if let orphan { await discard(orphan, using: client) }
            await runPass()
        }
    }

    /// Queues the job for deletion and tries at once, or sends one DELETE
    /// when there is no queue.
    private func discard(_ id: JobID, using client: EarmarkClient) async {
        guard let deletions = env.deletions else {
            _ = try? await client.deleteJob(id)
            return
        }
        try? await deletions.add([id])
        _ = await deletions.drain(using: client)
    }

    // MARK: Pass

    private func performPass(retrying: Set<String>) async {
        guard let client = await env.makeClient() else { return }
        let settings = await env.settings()
        let inFlight = await env.uploads.inFlightTickets()
        pruneSentTimes(running: Set(inFlight.map(\.id)).union(startedBodies.keys))
        sweepStaging(keeping: Set(inFlight.map(\.bodyFileName)).union(startedBodies.values))

        let scan: LibraryScan
        do {
            scan = try MeetingLibrary(roots: [MeetingsRoot(url: env.root)], timeZone: env.timeZone).scan()
        } catch {
            return
        }
        var seen = Set<String>()
        for entry in scan.entries {
            seen.insert(entry.folder.name)
            await process(entry, client: client, settings: settings, inFlight: inFlight,
                          retryRequested: retrying.contains(entry.folder.name))
        }
        for name in Array(statusMap.keys) where !seen.contains(name) {
            held[name] = nil
            await setStatus(name, .notNeeded)
        }
    }

    private func process(_ entry: LibraryEntry, client: EarmarkClient, settings: EarshotSettings,
                         inFlight: [UploadTicket], retryRequested: Bool) async {
        let folder = entry.folder
        let name = folder.name
        var allowUpload = true
        var step = TranscriptionPlan.decide(
            facts(entry, settings: settings, inFlight: inFlight, retryRequested: retryRequested))
        while true {
            switch step {
            case .leave:
                return
            case .show(let status):
                await setStatus(name, status)
                return
            case .awaitUpload:
                if let key = Self.savedState(folder)?.key {
                    keyToFolder[key] = folder
                    var candidates = Set(inFlight.filter { $0.meeting == key }.map(\.id))
                    if let id = awaited[key] { candidates.insert(id) }
                    let times = sentTimes()
                    let earliest = candidates.compactMap { id in times[id].map { (id: id, time: $0) } }
                        .min { $0.time < $1.time }
                    let status = UploadAnswerWait.status(percent: lastPercent[key], sentAt: earliest?.time,
                                                         now: env.clock.now())
                    await setStatus(name, status)
                    if let earliest, case .uploading = status {
                        armTimer(earliest.id, key: key)
                    }
                }
                return
            case .upload(let startOver):
                guard allowUpload else { return }
                allowUpload = false
                switch await startUpload(folder, client: client, settings: settings, startOver: startOver) {
                case .noUploadNeeded:
                    step = TranscriptionPlan.decide(
                        facts(entry, settings: settings, inFlight: inFlight, retryRequested: retryRequested))
                case .done:
                    return
                }
            case .poll:
                let runner = makeRunner(folder: folder, client: client, settings: settings)
                spawn(name) { [self] in await self.poll(folder: folder, runner: runner, settings: settings) }
                return
            case .finish(let state):
                let runner = makeRunner(folder: folder, client: client, settings: settings)
                held[name] = nil
                await setStatus(name, .done)
                spawn(name) { [self] in
                    await self.finishRemote(runner: runner, state: state)
                    await self.env.filesChanged(name)
                    return false
                }
                return
            }
        }
    }

    private func facts(_ entry: LibraryEntry, settings: EarshotSettings, inFlight: [UploadTicket],
                       retryRequested: Bool) -> MeetingTranscriptionFacts {
        let folder = entry.folder
        let name = folder.name
        let hasTranscript = Self.isFile(folder.fileURL(MeetingFolder.transcriptJSONFileName))
        let audio = folder.audio(.far)
        let audioBytes = audio.flatMap { Self.fileSize($0) }
        let saved = Self.savedState(folder)
        var currentKey: Result<String, TranscriptionProblem>?
        if let audio, !hasTranscript {
            let spec = TranscriptionJob(audio: audio, options: Self.options(settings),
                                        stagingDirectory: env.stagingDirectory)
            do {
                currentKey = .success(try spec.requestKey())
            } catch let error as EarmarkRequestError {
                currentKey = .failure(Self.problem(for: error))
            } catch {
                currentKey = .failure(.unexpected)
            }
        }
        var inFlightNow = false
        if let key = saved?.key {
            inFlightNow = inFlight.contains { $0.meeting == key } || awaited[key] != nil
        }
        return MeetingTranscriptionFacts(
            isUnfinished: RecordingFinisher.isUnfinished(folder), hasTranscript: hasTranscript,
            isIgnored: entry.isIgnored, audioBytes: audioBytes, saved: saved, currentKey: currentKey,
            uploadInFlight: inFlightNow, isBusy: tasks[name] != nil, held: held[name],
            retryRequested: retryRequested)
    }

    private enum UploadAttempt { case done, noUploadNeeded }

    private func startUpload(_ folder: MeetingFolder, client: EarmarkClient, settings: EarshotSettings,
                             startOver: Bool) async -> UploadAttempt {
        let name = folder.name
        let runner = makeRunner(folder: folder, client: client, settings: settings)
        do {
            switch try await runner.prepareUpload(startOver: startOver) {
            case .noUploadNeeded:
                return .noUploadNeeded
            case .upload(let prepared, let state):
                do {
                    let ticket = try await env.uploads.start(prepared, meeting: state.key, slot: Self.slot,
                                                             now: env.clock.now())
                    keyToFolder[state.key] = folder
                    awaited[state.key] = ticket.id
                    startedBodies[ticket.id] = ticket.bodyFileName
                    lastPercent[state.key] = nil
                    held[name] = nil
                    await setStatus(name, .uploading(percent: nil))
                    env.warmSummaryModel(.submit)
                } catch {
                    try? FileManager.default.removeItem(at: prepared.bodyURL)
                    await hold(name, .failed(.couldNotStage))
                }
                return .done
            }
        } catch {
            if let status = Self.classify(error) { await hold(name, status) }
            return .done
        }
    }

    private func sweepStaging(keeping: Set<String>) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: env.stagingDirectory.path) else { return }
        for name in names where !keeping.contains(name) {
            let url = env.stagingDirectory.appendingPathComponent(name)
            if Self.isFile(url) { try? fm.removeItem(at: url) }
        }
    }

    // MARK: Answer wait

    private func sentTimes() -> [UUID: Date] {
        if let sentAt { return sentAt }
        let loaded = sentLog.load()
        sentAt = loaded
        return loaded
    }

    private func saveSentTimes() {
        do {
            try sentLog.save(sentAt ?? [:])
        } catch {
            env.logger.error("could not save the upload sent times")
        }
    }

    /// Drops the times of uploads that are no longer running.
    private func pruneSentTimes(running: Set<UUID>) {
        let stale = sentTimes().keys.filter { !running.contains($0) }
        guard !stale.isEmpty else { return }
        for id in stale {
            sentAt?[id] = nil
            cancelTimer(id)
        }
        saveSentTimes()
    }

    private func cancelTimer(_ id: UUID) {
        answerTimers[id]?.task.cancel()
        answerTimers[id] = nil
    }

    private func armTimer(_ id: UUID, key: String) {
        guard answerTimers[id] == nil,
              let first = UploadAnswerWait.remaining(sentAt: sentTimes()[id], now: env.clock.now()) else { return }
        let token = UUID()
        let clock = env.clock
        let task = Task { [self] in
            var wait: TimeInterval? = first
            while let seconds = wait {
                do { try await clock.sleep(seconds: seconds) } catch { break }
                wait = await self.answerTimerFired(id, key: key)
            }
            self.answerTimerEnded(id, token)
        }
        answerTimers[id] = AnswerTimer(key: key, token: token, task: task)
    }

    /// Seconds to sleep again, or nil when the timer is done.
    private func answerTimerFired(_ id: UUID, key: String) async -> TimeInterval? {
        guard !answered.contains(id), let sent = sentTimes()[id],
              let folder = keyToFolder[key], case .uploading = statusMap[folder.name],
              awaited[key] == nil || awaited[key] == id else { return nil }
        if let left = UploadAnswerWait.remaining(sentAt: sent, now: env.clock.now()) { return left }
        await setStatus(folder.name, .awaitingAnswer)
        env.logger.info("upload sent; no answer from earmark yet")
        return nil
    }

    private func answerTimerEnded(_ id: UUID, _ token: UUID) {
        if answerTimers[id]?.token == token { answerTimers[id] = nil }
    }

    // MARK: Tasks

    private func spawn(_ name: String, _ work: @escaping @Sendable () async -> Bool) {
        let token = UUID()
        taskTokens[name] = token
        tasks[name] = Task { [self] in
            let again = await work()
            self.endTask(name, token)
            if again { await self.runPass() }
        }
    }

    private func endTask(_ name: String, _ token: UUID) {
        if taskTokens[name] == token {
            tasks[name] = nil
            taskTokens[name] = nil
        }
    }

    /// Runs the job to its result. True when a new pass should follow.
    private func poll(folder: MeetingFolder, runner: JobRunner<TranscriptionJob>,
                      settings: EarshotSettings) async -> Bool {
        let name = folder.name
        let (stream, continuation) = AsyncStream.makeStream(of: JobProgress.self)
        let consumer = Task { [self] in
            for await progress in stream { await self.applyProgress(progress, to: name) }
        }
        let outcome: Result<JobOutcome<EarmarkTranscript>, any Error>
        do {
            outcome = .success(try await runner.run(progress: { continuation.yield($0) }))
        } catch {
            outcome = .failure(error)
        }
        continuation.finish()
        await consumer.value

        switch outcome {
        case .failure(let error):
            if let status = Self.classify(error) { await hold(name, status) }
            return false
        case .success(.cleanedUp):
            return true
        case .success(.failed(let failure, _)):
            guard failure.reason == .skipped else {
                await setStatus(name, .failed(TranscriptionProblem(failure)))
                return false
            }
            let reason = (failure.detail.isEmpty || failure.detail == JobStatus.skipped.rawValue) ? nil : failure.detail
            guard store(folder, outcome: .skipped(reason: reason), settings: settings) else {
                await hold(name, .failed(.couldNotSave))
                return false
            }
            try? MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: Self.slot)).clear()
            await env.filesChanged(name)
            await setStatus(name, .done)
            await env.notify(TranscriptReadyNotice(requestKey: (try? runner.spec.requestKey()) ?? "skipped"))
            return false
        case .success(.finished(let transcript, let state)):
            guard store(folder, outcome: .transcribed(transcript, jobLanguage: nil), settings: settings) else {
                await hold(name, .failed(.couldNotSave))
                return false
            }
            await finishRemote(runner: runner, state: state)
            await env.filesChanged(name)
            held[name] = nil
            await setStatus(name, .done)
            await env.notify(TranscriptReadyNotice(requestKey: state.key))
            // After the notice, so the warm request never delays it. A poll after a
            // relaunch gets here too; a skipped job does not (nothing to summarize).
            env.warmSummaryModel(.transcript)
            return false
        }
    }

    private func finishRemote(runner: JobRunner<TranscriptionJob>, state: JobState) async {
        do {
            if case .failed = try await runner.finish(state) {
                env.logger.error("could not delete the finished job on earmark")
            }
        } catch {
            env.logger.error("could not clear the finished job")
        }
    }

    private func applyProgress(_ progress: JobProgress, to name: String) async {
        guard progress.retrying == nil else { return }
        let status: TranscriptionStatus
        switch progress.phase {
        case .waiting:
            switch progress.status {
            case .running?, .done?: status = .transcribing
            default: status = .waiting
            }
        case .done:
            status = .transcribing
        case .submitting, .deleting, .failed:
            return
        }
        await setStatus(name, status)
    }

    // MARK: Helpers

    private func setStatus(_ name: String, _ status: TranscriptionStatus) async {
        if statusMap[name] == status { return }
        statusMap[name] = status
        await env.statusChanged(name, status)
    }

    /// Keeps a failure or a wait in memory and shows it.
    private func hold(_ name: String, _ status: TranscriptionStatus) async {
        held[name] = status
        await setStatus(name, status)
    }

    private func makeRunner(folder: MeetingFolder, client: EarmarkClient,
                            settings: EarshotSettings) -> JobRunner<TranscriptionJob> {
        // finish() never reads the audio, so a folder whose audio is gone still gets its DELETE.
        let audio = folder.audio(.far) ?? folder.fileURL(RecordingFinisher.flacFileName)
        return JobRunner(
            spec: TranscriptionJob(audio: audio, options: Self.options(settings),
                                   stagingDirectory: env.stagingDirectory),
            client: client, clock: env.clock,
            store: MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: Self.slot)),
            policy: env.policy)
    }

    /// The folder whose far slot is for `key`.
    private func folder(forKey key: String) -> MeetingFolder? {
        func holds(_ folder: MeetingFolder) -> Bool {
            Self.savedState(folder)?.key == key
        }
        if let known = keyToFolder[key], holds(known) { return known }
        guard let scan = try? MeetingLibrary(roots: [MeetingsRoot(url: env.root)], timeZone: env.timeZone).scan()
        else { return nil }
        return scan.entries.map(\.folder).first(where: holds)
    }

    /// Writes transcript.json and transcript.md for the far channel, speaker ROOM.
    private func store(_ folder: MeetingFolder, outcome: ChannelResult.Outcome,
                       settings: EarshotSettings) -> Bool {
        let document = TranscriptDocument.assemble(
            title: folder.transcriptTitle(),
            results: [ChannelResult(channel: .far, speaker: SpeakerLabel.room, outcome: outcome)],
            requestedLanguage: try? WhisperLanguage.normalize(settings.language),
            generatedAt: MeetingTime.isoSeconds(env.clock.now(), timeZone: env.timeZone))
        do {
            try folder.writeTranscript(document)
            return true
        } catch {
            return false
        }
    }

    private static func options(_ settings: EarshotSettings) -> TranscriptionOptions {
        TranscriptionOptions(initialPrompt: settings.glossary, language: settings.language)
    }

    private static func savedState(_ folder: MeetingFolder) -> JobState? {
        try? MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: Self.slot)).load()
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func fileSize(_ url: URL) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
    }

    static func problem(for error: EarmarkRequestError) -> TranscriptionProblem {
        switch error {
        case .unknownLanguage: return .unknownLanguage
        case .fileMissing, .fileEmpty, .fileChanged: return .unreadableAudio
        case .stagingFailed: return .couldNotStage
        case .invalidForm, .emptyTranscript, .emptyInstructions, .instructionsTooLong: return .unexpected
        }
    }

    /// The status a thrown error gives; nil for a cancelled task.
    static func classify(_ error: any Error) -> TranscriptionStatus? {
        if error is CancellationError { return nil }
        if let error = error as? EarmarkError {
            if error.isTokenRejection { return .waitingForEarmark(.tokenRejected) }
            if JobRunner<TranscriptionJob>.isTransient(error) { return .waitingForEarmark(.unreachable) }
            return .failed(.earmarkError(status: error.status, detail: error.detail))
        }
        if let error = error as? EarmarkRequestError { return .failed(problem(for: error)) }
        if error is JobRunnerError { return .failed(.unexpected) }
        return .failed(.couldNotSave)
    }
}
