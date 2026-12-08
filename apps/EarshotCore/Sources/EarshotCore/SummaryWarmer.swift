import Foundation

/// The `state` of a 202 from POST /v1/summaries/warm. Never holds earmark's text.
public enum SummaryWarmState: Sendable, Equatable {
    case loading
    case alwaysLoaded
    /// Any other string, no "state", a non-string "state", or a body that is not a JSON object.
    case other
}

public enum SummaryWarmTrigger: String, Sendable, CaseIterable {
    /// A recording was submitted for transcription.
    case submit
    /// The user opened a meeting with a transcript and no summary.
    case opened
    /// A finished job's transcript was written.
    case transcript
}

/// What one attempt that got past the limit came to. Each is one log line.
public enum SummaryWarmResult: String, Sendable, CaseIterable {
    /// 202, any body.
    case accepted
    /// 401 to the warm call.
    case tokenRejected = "token-rejected"
    /// 503 to the warm call.
    case unavailable
    /// Any other status to the warm call.
    case otherStatus = "other-status"
    /// The warm call got no answer (or was cancelled).
    case noResponse = "no-response"
    /// whoami gave a version below 1.4; nothing was sent.
    case serverTooOld = "server-too-old"
    /// whoami failed, was 404, was unreadable, or had no api_version that is a version; nothing was sent.
    case versionUnknown = "version-unknown"
}

public enum SummaryWarmOutcome: Sendable, Equatable {
    /// makeClient gave nil: nothing claimed, sent or logged.
    case notSetUp
    /// Inside 2 minutes of the last attempt: nothing sent or logged.
    case tooSoon
    /// The slot was claimed and one line logged.
    case done(SummaryWarmResult)
}

public enum SummaryWarmRule {
    public static let minimumInterval: TimeInterval = 120

    /// True when last is nil, when now < last (a clock moved back), or when
    /// now.timeIntervalSince(last) >= minimumInterval.
    public static func isDue(now: Date, last: Date?) -> Bool {
        guard let last else { return true }
        if now < last { return true }
        return now.timeIntervalSince(last) >= minimumInterval
    }

    /// transcript.json is a regular file and nothing at all is at notes.md
    /// (a file, an unreadable file, a directory or a dangling symlink all
    /// count as a summary). Reads no file contents.
    public static func wantsWarm(_ folder: MeetingFolder) -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.fileURL(MeetingFolder.transcriptJSONFileName).path,
                            isDirectory: &isDirectory), !isDirectory.boolValue else { return false }
        // attributesOfItem looks at the link itself, so a dangling symlink counts as present.
        return (try? fm.attributesOfItem(atPath: folder.fileURL(MeetingFolder.notesFileName).path)) == nil
    }

    /// nil (send) when identity.apiVersion supports the route; .serverTooOld
    /// when it parsed and is below 1.4; .versionUnknown when it did not parse.
    public static func versionResult(_ identity: EarmarkIdentity) -> SummaryWarmResult? {
        guard let version = identity.apiVersion else { return .versionUnknown }
        return version.supportsSummaryWarm ? nil : .serverTooOld
    }

    /// For an error of the warm call itself.
    public static func result(forWarmError error: any Error) -> SummaryWarmResult {
        guard let error = error as? EarmarkError else { return .noResponse }
        switch error.reason {
        case .unauthorized: return .tokenRejected
        case .unavailable: return .unavailable
        case .noResponse: return .noResponse
        default: return .otherStatus
        }
    }
}

/// The time of the last attempt, in whole seconds. Holds a time only.
public struct SummaryWarmStamp: Sendable {
    private struct Document: Decodable { let sentAt: Int64
        enum CodingKeys: String, CodingKey { case sentAt = "sent_at" }
    }

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// nil when the file is missing, unreadable, or not {"sent_at": <integer>}.
    public func load() -> Date? {
        guard let data = try? Data(contentsOf: fileURL),
              let document = try? JSONDecoder().decode(Document.self, from: data) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(document.sentAt))
    }

    /// {"sent_at": <whole seconds>} through AtomicFile.write. Throws when it cannot write.
    public func save(_ date: Date) throws {
        let seconds = Int64(date.timeIntervalSince1970.rounded(.down))
        try AtomicFile.write("{\"sent_at\":\(seconds)}", to: fileURL)
    }
}

public struct SummaryWarmerEnvironment: Sendable {
    public var clock: any Clock
    public var logger: AppLogger
    /// Where the last attempt's time is kept; nil keeps it in memory only.
    public var stampFile: URL?
    /// nil when no server or no token is stored. Its transport must be the
    /// plain one, never TokenRejectionWatch: a 401 here is not news for the user.
    public var makeClient: @Sendable () async -> EarmarkClient?

    public init(clock: any Clock, logger: AppLogger, stampFile: URL?,
                makeClient: @escaping @Sendable () async -> EarmarkClient?) {
        self.clock = clock
        self.logger = logger
        self.stampFile = stampFile
        self.makeClient = makeClient
    }
}

/// Asks earmark to load the summary model ahead of a summary (contract section
/// 18). Fire-and-forget: it never throws, never retries, shows nothing, and
/// sends at most one attempt per two minutes whatever asks (DESIGN 4.1).
public actor SummaryWarmer {
    private let env: SummaryWarmerEnvironment
    private nonisolated let tracker = WarmTaskTracker()
    private var last: Date?
    private var loadedStamp = false
    /// `endpoint.description` of the servers whose whoami said 1.4 or later.
    private var known: Set<String> = []

    public init(environment: SummaryWarmerEnvironment) {
        env = environment
    }

    /// One attempt. Never throws, never retries.
    public func warm(_ trigger: SummaryWarmTrigger) async -> SummaryWarmOutcome {
        guard let client = await env.makeClient() else { return .notSetUp }
        // No await from here to the claim: two triggers at once send one request.
        let now = env.clock.now()
        if !loadedStamp {
            loadedStamp = true
            if let stored = env.stampFile.flatMap({ SummaryWarmStamp(fileURL: $0).load() }) {
                last = max(last ?? stored, stored)
            }
        }
        guard SummaryWarmRule.isDue(now: now, last: last) else { return .tooSoon }
        last = now
        if let file = env.stampFile { try? SummaryWarmStamp(fileURL: file).save(now) }

        let server = client.endpoint.description
        if !known.contains(server) {
            let identity: EarmarkIdentity
            do {
                identity = try await client.whoami()
            } catch {
                return finish(trigger, .versionUnknown)
            }
            if let refusal = SummaryWarmRule.versionResult(identity) {
                return finish(trigger, refusal)
            }
            known.insert(server)
        }

        let result: SummaryWarmResult
        do {
            _ = try await client.warmSummaryModel()
            result = .accepted
        } catch {
            if let error = error as? EarmarkError, error.reason == .notFound { known.remove(server) }
            result = SummaryWarmRule.result(forWarmError: error)
        }
        return finish(trigger, result)
    }

    private func finish(_ trigger: SummaryWarmTrigger, _ result: SummaryWarmResult) -> SummaryWarmOutcome {
        env.logger.info("summary warm \(trigger): \(result)")
        return .done(result)
    }

    /// nil when folder is nil or has a summary or no transcript (nothing
    /// claimed or logged); else warm(.opened).
    public func warmIfUnsummarized(_ folder: MeetingFolder?) async -> SummaryWarmOutcome? {
        guard let folder, SummaryWarmRule.wantsWarm(folder) else { return nil }
        return await warm(.opened)
    }

    /// Starts warm(trigger) in a new Task and returns at once.
    @discardableResult
    public nonisolated func fire(_ trigger: SummaryWarmTrigger) -> Task<SummaryWarmOutcome, Never> {
        tracker.launch { await self.warm(trigger) }
    }

    /// Starts a Task that awaits `folder()`, then warmIfUnsummarized; returns at once.
    @discardableResult
    public nonisolated func meetingOpened(
        _ folder: @escaping @Sendable () async -> MeetingFolder?) -> Task<SummaryWarmOutcome?, Never> {
        tracker.launch { await self.warmIfUnsummarized(await folder()) }
    }

    /// Awaits every task fire/meetingOpened started so far, and any started
    /// meanwhile, until none is left. For tests and DEBUG helpers.
    public nonisolated func waitForIdle() async {
        while true {
            let waiters = tracker.snapshot()
            if waiters.isEmpty { return }
            for wait in waiters { await wait() }
        }
    }
}

/// Keeps the warmer's own tasks so tests can wait for them. A task is inserted
/// under the lock, and its end removes it under the same lock, so a task that
/// ends at once is still removed.
private final class WarmTaskTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [UUID: @Sendable () async -> Void] = [:]

    func launch<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> Task<T, Never> {
        let id = UUID()
        lock.lock()
        defer { lock.unlock() }
        let task = Task { [self] in
            let value = await body()
            remove(id)
            return value
        }
        waiters[id] = { _ = await task.value }
        return task
    }

    private func remove(_ id: UUID) {
        lock.lock()
        waiters[id] = nil
        lock.unlock()
    }

    func snapshot() -> [@Sendable () async -> Void] {
        lock.lock()
        defer { lock.unlock() }
        return Array(waiters.values)
    }
}
