import Foundation
import Testing
import EarshotCore

/// A flag a transport handler sets, read by the test afterwards.
final class SeenFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool?

    func record(_ seen: Bool) { lock.withLock { if value == nil { value = seen } } }
    /// nil until recorded; the first recorded value after.
    var recorded: Bool? { lock.withLock { value } }
}

/// A temp meetings root, finished meetings with transcripts, and a summarizer
/// builder that records every status and every notes event.
final class SummaryHarness: @unchecked Sendable {
    static let utc = TimeZone(identifier: "UTC")!
    static let defaultTranscript = "# Transcript - Weekly sync\n\n**[00:00:01] ROOM:** we agreed the budget\n\n"

    let dir: URL
    let root: URL
    let transport = FakeTransport()
    let clock = FakeClock()
    let sink = MemoryLogSink()

    private let lock = NSLock()
    private var statusLog: [(folder: String, status: SummaryStatus)] = []
    private var notesLog: [String] = []
    private var isConfigured = true
    private var meetingCount = 0
    private var currentToken = TestEnv.token

    init() throws {
        dir = try RepoFiles.temporaryDirectory()
        root = dir.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    var configured: Bool {
        get { lock.withLock { isConfigured } }
        set { lock.withLock { isConfigured = newValue } }
    }

    /// The token `makeClient` uses; a test changes it to model a rotation.
    var token: EarmarkToken {
        get { lock.withLock { currentToken } }
        set { lock.withLock { currentToken = newValue } }
    }

    /// Every status change, in order.
    var statuses: [(folder: String, status: SummaryStatus)] { lock.withLock { statusLog } }
    /// The folder names notesWritten was called with, in order.
    var notesEvents: [String] { lock.withLock { notesLog } }
    var logger: AppLogger { AppLogger(category: "test", sink: sink) }

    /// The statuses recorded for one folder, in order.
    func statuses(of folder: MeetingFolder) -> [SummaryStatus] {
        statuses.filter { $0.folder == folder.name }.map(\.status)
    }

    /// Yields until the folder's log holds `status`, so a test does not rely on
    /// the order of the progress stream's task. False when it never does (bounded).
    func waitForStatus(_ status: SummaryStatus, of folder: MeetingFolder) async -> Bool {
        for _ in 0..<1_000_000 {
            if statuses(of: folder).contains(status) { return true }
            await Task.yield()
        }
        return false
    }

    /// A finished meeting. With `transcribed`, transcript.json (empty segments)
    /// and, unless `transcriptMarkdown` is nil, transcript.md.
    @discardableResult
    func meeting(title: String? = "Weekly sync", transcriptMarkdown: String? = SummaryHarness.defaultTranscript,
                 transcribed: Bool = true) throws -> MeetingFolder {
        let index = lock.withLock { () -> Int in
            meetingCount += 1
            return meetingCount
        }
        let started = FakeClock.defaultStart.addingTimeInterval(Double(index) * 3600)
        let folder = try MeetingFolder.create(in: root, startedAt: started, title: title, timeZone: Self.utc)
        let record = MeetingRecord.newRecording(
            title: title, mode: .inPerson, profile: MeetingRecorder.profile, farDevice: "iPhone Microphone",
            nearDevice: nil, sampleRate: 16_000, farChannels: 1, nearChannels: nil,
            startedAt: started, endedAt: started.addingTimeInterval(60), durationSeconds: 60,
            stopReason: "manual", files: MeetingRecord.Files(farRemote: "far_remote.flac"),
            timeZone: Self.utc)
        try folder.writeRecord(record)
        if transcribed {
            try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.fileURL("transcript.json"))
            if let transcriptMarkdown {
                try Data(transcriptMarkdown.utf8).write(to: folder.fileURL("transcript.md"))
            }
        }
        return folder
    }

    func summarizer(policy: JobRunnerPolicy = JobRunnerPolicy(),
                    transport override: (any HTTPTransport)? = nil) -> PhoneSummarizer {
        let transport: any HTTPTransport = override ?? self.transport
        return PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            root: root, clock: clock, timeZone: Self.utc, policy: policy, logger: logger,
            makeClient: { [self] in
                configured ? EarmarkClient(endpoint: TestEnv.endpoint, token: token, transport: transport) : nil
            },
            statusChanged: { [self] folder, status in lock.withLock { statusLog.append((folder, status)) } },
            notesWritten: { [self] folder in lock.withLock { notesLog.append(folder) } }))
    }

    func stateFile(_ folder: MeetingFolder) -> MeetingJobStateFile {
        MeetingJobStateFile(folder: folder.url, slot: .summary)
    }

    func savedState(_ folder: MeetingFolder) -> JobState? { try? stateFile(folder).load() }

    func stateFileExists(_ folder: MeetingFolder) -> Bool {
        FileManager.default.fileExists(atPath: stateFile(folder).fileURL.path)
    }

    /// The request key of the folder's summary input and the default instructions.
    func key(_ folder: MeetingFolder) throws -> String {
        let input = try #require(try folder.summaryInput())
        return try SummaryJob(transcript: input).requestKey()
    }

    /// Saves a state for the folder; the key is the current one unless given.
    func saveSummary(_ folder: MeetingFolder, _ phase: JobPhase, key: String? = nil,
                     jobID: JobID? = TestEnv.jobID, failure: JobFailure? = nil) throws {
        let id = phase == .submitting || phase == .failed ? nil : jobID
        let used = try key ?? self.key(folder)
        try stateFile(folder).save(JobState(key: used, phase: phase, jobID: id,
                                            startedAt: FakeClock.defaultStart, failure: failure))
    }

    /// "METHOD /path" for each request of the fake transport, in order.
    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }

    /// Answers a job's whole life: accepted, done, the summary, the DELETE.
    func scriptSuccess(_ id: JobID = TestEnv.jobID, text: String = "## Summary\nWe agreed.") {
        transport.enqueue(JobScript.accepted(id))
        transport.enqueue(JobScript.job(id, "done", kind: "summary"))
        transport.enqueue(JobScript.summary(id, text: text))
        transport.enqueue(JobScript.deleted(id))
    }
}
