import Foundation
import Testing
import EarshotCore

/// A scripted earmark for link tests: answers whoami, POST /v1/links, the job
/// view, the transcript and DELETE from fields a test can change.
final class LinkServer: @unchecked Sendable {
    static let jobID = JobID("9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90")!
    static let title = "The roadmap, explained"

    private let lock = NSLock()
    private var versionText: String? = "1.5"
    private var postAnswer: HTTPResponse = JobScript.accepted(LinkServer.jobID)
    private var jobAnswers: [HTTPResponse] = [LinkServer.jobView("done")]
    private var transcriptAnswer: HTTPResponse = LinkServer.transcriptView()
    private var deleteAnswer: HTTPResponse = JobScript.deleted(LinkServer.jobID)
    private var whoamiFailure: HTTPResponse?
    private var jobFailure: (any Error)?
    private var deleteError: (any Error)?
    private var requestHook: (@Sendable (HTTPRequest) -> Void)?

    var version: String? {
        get { lock.withLock { versionText } }
        set { lock.withLock { versionText = newValue } }
    }
    var post: HTTPResponse {
        get { lock.withLock { postAnswer } }
        set { lock.withLock { postAnswer = newValue } }
    }
    /// Job views, used in order; the last one repeats.
    var jobs: [HTTPResponse] {
        get { lock.withLock { jobAnswers } }
        set { lock.withLock { jobAnswers = newValue } }
    }
    var transcript: HTTPResponse {
        get { lock.withLock { transcriptAnswer } }
        set { lock.withLock { transcriptAnswer = newValue } }
    }
    var delete: HTTPResponse {
        get { lock.withLock { deleteAnswer } }
        set { lock.withLock { deleteAnswer = newValue } }
    }
    var whoamiOverride: HTTPResponse? {
        get { lock.withLock { whoamiFailure } }
        set { lock.withLock { whoamiFailure = newValue } }
    }
    /// A thrown error for every job GET (the network is down).
    var jobGetFailure: (any Error)? {
        get { lock.withLock { jobFailure } }
        set { lock.withLock { jobFailure = newValue } }
    }

    /// A thrown error for every DELETE (the app was killed or the network went).
    var deleteFailure: (any Error)? {
        get { lock.withLock { deleteError } }
        set { lock.withLock { deleteError = newValue } }
    }

    static func jobView(_ status: String, title: String? = LinkServer.title, source: String? = "youtube",
                        duration: Double? = 9.8, error: String? = nil, id: JobID = LinkServer.jobID) -> HTTPResponse {
        var object: [String: Any] = ["job_id": id.rawValue, "kind": "transcription", "status": status,
                                     "language": "en"]
        object["title"] = title ?? NSNull()
        object["source"] = source ?? NSNull()
        object["duration_s"] = duration ?? NSNull()
        object["error"] = error ?? NSNull()
        return .json(200, JobScript.body(object))
    }

    static func transcriptView(id: JobID = LinkServer.jobID) -> HTTPResponse {
        let segments: [[String: Any]] = [["start": 0.0, "end": 4.2, "text": "Here is the roadmap."],
                                         ["start": 4.2, "end": 9.8, "text": "It has three parts."]]
        return .json(200, JobScript.body(["job_id": id.rawValue, "language": "en", "duration_s": 9.8,
                                          "segments": segments, "warnings": [String]()]))
    }

    /// Runs for every request before it is answered.
    var onRequest: (@Sendable (HTTPRequest) -> Void)? {
        get { lock.withLock { requestHook } }
        set { lock.withLock { requestHook = newValue } }
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        onRequest?(request)
        let path = request.url.path
        switch (request.method, path) {
        case (.get, "/v1/whoami"):
            if let override = whoamiOverride { return override }
            guard let version else { return .json(200, #"{"label":"operator"}"#) }
            return .json(200, JobScript.body(["label": "operator", "api_version": version]))
        case (.post, "/v1/links"):
            return post
        case (.delete, _):
            if let failure = deleteFailure { throw failure }
            return delete
        case (.get, _) where path.hasSuffix("/transcript"):
            return transcript
        case (.get, _):
            if let failure = jobGetFailure { throw failure }
            return lock.withLock { jobAnswers.count > 1 ? jobAnswers.removeFirst() : jobAnswers[0] }
        default:
            throw FakeTransport.Unscripted(method: request.method, url: request.url)
        }
    }
}

/// A temp meetings root, a scripted earmark and a link transcriber builder.
final class LinkHarness: @unchecked Sendable {
    static let berlin = TimeZone(identifier: "Europe/Berlin")!
    static let youtube = "https://youtu.be/k3Jx9Qp2LmA"

    let dir: URL
    let root: URL
    let server = LinkServer()
    let transport = FakeTransport()
    let clock = FakeClock()
    let sink = MemoryLogSink()
    let queue: EarmarkDeletionQueue
    let warms = WarmTriggerLog()

    private let lock = NSLock()
    private var rowLog: [[LinkRow]] = []
    private var noticeLog: [LinkReadyNotice] = []
    private var changedLog: [String] = []
    private var protectedLog: [URL] = []
    private var isConfigured = true
    private var currentSettings = EarshotSettings()
    private var changeHook: (@Sendable (String) -> Void)?
    private var protectHook: (@Sendable (URL) -> Void)?
    private var eventLog: [String] = []

    init() throws {
        dir = try RepoFiles.temporaryDirectory()
        root = dir.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        queue = EarmarkDeletionQueue(fileURL: PhoneMeetingsLocation.deletionQueue(root: root), clock: clock,
                                     logger: AppLogger(category: "test", sink: sink))
        transport.setHandler { [server] request in try server.handle(request) }
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    var configured: Bool {
        get { lock.withLock { isConfigured } }
        set { lock.withLock { isConfigured = newValue } }
    }
    var settings: EarshotSettings {
        get { lock.withLock { currentSettings } }
        set { lock.withLock { currentSettings = newValue } }
    }
    /// Runs when `filesChanged` is called, with the folder name.
    var onFilesChanged: (@Sendable (String) -> Void)? {
        get { lock.withLock { changeHook } }
        set { lock.withLock { changeHook = newValue } }
    }

    /// Runs when `protectFolder` is called, with the staging folder.
    var onProtect: (@Sendable (URL) -> Void)? {
        get { lock.withLock { protectHook } }
        set { lock.withLock { protectHook = newValue } }
    }

    /// "warm.<trigger>", "files" and "notice", in the order they happened.
    var events: [String] { lock.withLock { eventLog } }

    var rowHistory: [[LinkRow]] { lock.withLock { rowLog } }
    var notices: [LinkReadyNotice] { lock.withLock { noticeLog } }
    var filesChanged: [String] { lock.withLock { changedLog } }
    var protectedFolders: [URL] { lock.withLock { protectedLog } }

    /// The statuses shown for one entry, in order, without repeats.
    func statuses(of id: String) -> [LinkStatus] {
        var out: [LinkStatus] = []
        for rows in rowHistory {
            guard let status = rows.first(where: { $0.id == id })?.status else { continue }
            if out.last != status { out.append(status) }
        }
        return out
    }

    func transcriber(policy: JobRunnerPolicy = JobRunnerPolicy(),
                     clock clockOverride: (any Clock)? = nil,
                     transport transportOverride: (any HTTPTransport)? = nil,
                     shareInbox: ShareInbox? = nil) -> LinkTranscriber {
        LinkTranscriber(environment: LinkTranscriberEnvironment(
            root: root, clock: clockOverride ?? clock, timeZone: Self.berlin, policy: policy,
            logger: AppLogger(category: "links", sink: sink),
            makeClient: { [self] in
                configured ? EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token,
                                           transport: transportOverride ?? transport) : nil
            },
            settings: { [self] in settings },
            notify: { [self] notice in lock.withLock { noticeLog.append(notice); eventLog.append("notice") } },
            rowsChanged: { [self] rows in lock.withLock { rowLog.append(rows) } },
            deletions: queue,
            filesChanged: { [self] name in
                let hook = lock.withLock { () -> (@Sendable (String) -> Void)? in
                    changedLog.append(name)
                    eventLog.append("files")
                    return changeHook
                }
                hook?(name)
            },
            warmSummaryModel: { [self] trigger in
                warms.record(trigger)
                lock.withLock { eventLog.append("warm.\(trigger.rawValue)") }
            },
            protectFolder: { [self] url in
                let hook = lock.withLock { () -> (@Sendable (URL) -> Void)? in
                    protectedLog.append(url)
                    return protectHook
                }
                hook?(url)
            },
            shareInbox: shareInbox))
    }

    // MARK: Files

    var ledgerURL: URL { PhoneMeetingsLocation.linkLedger(root: root) }
    var ledger: LinkLedger { LinkLedger(fileURL: ledgerURL) }

    func ledgerJSON() -> String? { try? String(contentsOf: ledgerURL, encoding: .utf8) }

    func writeLedger(_ json: String) throws { try Data(json.utf8).write(to: ledgerURL) }

    /// The visible meeting folders, sorted.
    func meetingFolders() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }

    func hiddenNames() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { $0.hasPrefix(".") }.sorted()
    }

    func folder(_ name: String) -> MeetingFolder { MeetingFolder(url: root.appendingPathComponent(name)) }

    /// A ledger entry as the app would have written it, in the given phase.
    @discardableResult
    func writeEntry(_ link: String = LinkHarness.youtube, phase: JobPhase, jobID: JobID? = nil,
                    folder: String? = nil, resubmits: Int = 0) throws -> LinkEntry {
        guard case .success(let address) = LinkAddress.check(link) else { throw CocoaError(.fileReadCorruptFile) }
        var entry = try LinkEntry.new(address, settings: settings, now: clock.now())
        entry.job.phase = phase
        entry.job.jobID = jobID
        entry.job.resubmits = resubmits
        if phase != .submitting { entry.job.submittedAt = entry.job.startedAt }
        entry.folder = folder
        try ledger.add(entry)
        return entry
    }

    // MARK: Requests

    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }
    var posts: [FakeTransport.Sent] {
        transport.sent.filter { $0.request.method == .post && $0.request.url.path == "/v1/links" }
    }
    func count(_ call: String) -> Int { calls.filter { $0 == call }.count }

    /// Adds the link and waits until every task is done.
    func addAndWait(_ transcriber: LinkTranscriber, _ text: String = LinkHarness.youtube) async throws -> LinkRow {
        let result = await transcriber.add(text)
        await transcriber.waitForIdle()
        return try result.get()
    }
}
