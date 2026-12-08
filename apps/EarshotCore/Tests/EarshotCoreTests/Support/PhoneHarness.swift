import Foundation
import Testing
import EarshotCore

/// Records each `filesChanged` call: the folder name, and whether transcript.json
/// and .earmark.json existed at that moment.
final class FilesChangedLog: @unchecked Sendable {
    struct Call: Equatable {
        let folder: String
        let transcriptExisted: Bool
        let jobFileExisted: Bool
    }

    private let root: URL
    private let lock = NSLock()
    private var recorded: [Call] = []

    init(root: URL) { self.root = root }

    func record(_ folder: String) {
        let base = root.appendingPathComponent(folder, isDirectory: true)
        let call = Call(
            folder: folder,
            transcriptExisted: FileManager.default.fileExists(atPath: base.appendingPathComponent("transcript.json").path),
            jobFileExisted: FileManager.default.fileExists(atPath: base.appendingPathComponent(".earmark.json").path))
        lock.withLock { recorded.append(call) }
    }

    var calls: [Call] { lock.withLock { recorded } }
}

/// A temp meetings root and staging folder, the fakes, and a transcriber builder.
final class PhoneHarness: @unchecked Sendable {
    static let utc = TimeZone(identifier: "UTC")!

    let dir: URL
    let root: URL
    let staging: URL
    let transport = FakeTransport()
    let clock = FakeClock()
    let uploads: FakeBackgroundUploads
    let sink = MemoryLogSink()
    let filesChanged: FilesChangedLog
    /// The triggers the transcriber asked to warm the summary model for.
    let warms = WarmTriggerLog()
    /// Replaces the recording of warm triggers, for transcribers built afterwards.
    var warmOverride: (@Sendable (SummaryWarmTrigger) -> Void)? {
        get { lock.withLock { warmHandler } }
        set { lock.withLock { warmHandler = newValue } }
    }

    private let lock = NSLock()
    private var statusLog: [(folder: String, status: TranscriptionStatus)] = []
    private var noticeLog: [TranscriptReadyNotice] = []
    private var rejections = 0
    private var isConfigured = true
    private var currentSettings = EarshotSettings()
    private var meetingCount = 0
    private var currentToken = TestEnv.token
    private var warmHandler: (@Sendable (SummaryWarmTrigger) -> Void)?

    /// The token `makeClient` uses; a test changes it to model a rotation.
    var token: EarmarkToken {
        get { lock.withLock { currentToken } }
        set { lock.withLock { currentToken = newValue } }
    }

    init() throws {
        dir = try RepoFiles.temporaryDirectory()
        root = dir.appendingPathComponent("Meetings", isDirectory: true)
        staging = dir.appendingPathComponent("Uploads", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        uploads = FakeBackgroundUploads(stagingDirectory: staging)
        filesChanged = FilesChangedLog(root: root)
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

    var statuses: [(folder: String, status: TranscriptionStatus)] { lock.withLock { statusLog } }
    var notices: [TranscriptReadyNotice] { lock.withLock { noticeLog } }
    var tokenRejections: Int { lock.withLock { rejections } }

    /// The statuses recorded for one folder, in order.
    func statuses(of folder: MeetingFolder) -> [TranscriptionStatus] {
        statuses.filter { $0.folder == folder.name }.map(\.status)
    }

    /// A finished in-person meeting with far-channel audio of `audioBytes` bytes.
    @discardableResult
    func meeting(title: String? = "Weekly sync", audioBytes: Int = 4096,
                 format: String = "flac") throws -> MeetingFolder {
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
            stopReason: "manual", files: MeetingRecord.Files(farRemote: "far_remote.\(format)"),
            timeZone: Self.utc)
        try folder.writeRecord(record)
        try Data(repeating: 7, count: audioBytes).write(to: folder.fileURL("far_remote.\(format)"))
        return folder
    }

    /// root/.earshot-upload-sent.json
    var sentLogURL: URL { PhoneMeetingsLocation.uploadSentLog(root: root) }

    func transcriber(policy: JobRunnerPolicy = JobRunnerPolicy(), clock override: (any Clock)? = nil) -> PhoneTranscriber {
        PhoneTranscriber(environment: PhoneTranscriberEnvironment(
            root: root, stagingDirectory: staging, clock: override ?? clock, timeZone: Self.utc, policy: policy,
            logger: AppLogger(category: "test", sink: sink), uploads: uploads,
            makeClient: { [self] in configured ? EarmarkClient(endpoint: TestEnv.endpoint, token: token, transport: transport) : nil },
            settings: { [self] in settings },
            notify: { [self] notice in lock.withLock { noticeLog.append(notice) } },
            tokenRejected: { [self] in lock.withLock { rejections += 1 } },
            statusChanged: { [self] folder, status in lock.withLock { statusLog.append((folder, status)) } },
            filesChanged: { [self] folder in filesChanged.record(folder) },
            warmSummaryModel: { [self] trigger in
                if let handler = warmOverride { handler(trigger) } else { warms.record(trigger) }
            }))
    }

    func jobFile(_ folder: MeetingFolder) -> MeetingJobStateFile {
        MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: "far"))
    }

    func savedState(_ folder: MeetingFolder) -> JobState? {
        try? jobFile(folder).load()
    }

    /// The request key for the folder's audio and the harness settings (or `settings`).
    func key(_ folder: MeetingFolder, settings override: EarshotSettings? = nil) throws -> String {
        let used = override ?? settings
        let audio = try #require(folder.audio(.far))
        return try TranscriptionJob(
            audio: audio, options: TranscriptionOptions(initialPrompt: used.glossary, language: used.language),
            stagingDirectory: staging).requestKey()
    }

    /// Saves a state for the folder with its current request key.
    func save(_ phase: JobPhase, for folder: MeetingFolder, jobID: JobID? = TestEnv.jobID,
              failure: JobFailure? = nil) throws {
        let id = phase == .submitting || phase == .failed ? nil : jobID
        try jobFile(folder).save(JobState(key: try key(folder), phase: phase, jobID: id,
                                          startedAt: FakeClock.defaultStart, failure: failure))
    }

    /// A pass, then the ticket of the upload it started.
    func upload(_ transcriber: PhoneTranscriber) async throws -> UploadTicket {
        await transcriber.runPass()
        return try #require(uploads.started.last?.ticket)
    }

    func accepted(_ id: JobID = TestEnv.jobID) -> UploadResult { .response(JobScript.accepted(id)) }

    /// Answers the poll of a job that is done: job view, transcript, DELETE.
    func scriptDone(_ id: JobID = TestEnv.jobID, texts: [String] = ["hello", "world"]) {
        transport.enqueue(JobScript.job(id, "done"))
        transport.enqueue(JobScript.transcript(id, texts: texts))
        transport.enqueue(JobScript.deleted(id))
    }

    /// "METHOD /path" for each request, in order.
    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }
}
