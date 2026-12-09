import Foundation
import Testing
import EarshotCore

/// A temp meetings folder (with business/ and personal/), the app's
/// Transcription folder, the fakes, builders for meetings and scripts, and a
/// transcriber builder.
final class MacTranscriberHarness: @unchecked Sendable {
    static let utc = TimeZone(identifier: "UTC")!

    let dir: URL
    let root: URL
    let support: URL
    let staging: URL
    let queueFile: URL
    let transport = FakeTransport()
    let clock = FakeClock()
    let sink = MemoryLogSink()
    let deletions: EarmarkDeletionQueue
    /// The triggers the transcriber asked to warm the summary model for.
    let warms = WarmTriggerLog()
    /// Replaces the recording of warm triggers, for transcribers built afterwards.
    var warmOverride: (@Sendable (SummaryWarmTrigger) -> Void)? {
        get { lock.withLock { warmHandler } }
        set { lock.withLock { warmHandler = newValue } }
    }

    private let lock = NSLock()
    private var itemLog: [MacTranscriptionItem] = []
    private var noticeLog: [TranscriptReadyNotice] = []
    private var isConfigured = true
    private var isRootAvailable = true
    private var currentSettings = EarshotSettings()
    private var meetingCount = 0
    private var currentToken = TestEnv.token
    private var otherTransport: (any HTTPTransport)?
    private var hook: (@Sendable (MacTranscriptWriteStep) -> Void)?
    private var linker: (@Sendable (String, String) -> Int32)?
    private var warmHandler: (@Sendable (SummaryWarmTrigger) -> Void)?
    private var layoutValue: MeetingsLayout?

    init() throws {
        let fm = FileManager.default
        dir = try RepoFiles.temporaryDirectory()
        root = dir.appendingPathComponent("Meetings", isDirectory: true)
        support = dir.appendingPathComponent("AppSupport", isDirectory: true)
        staging = MacTranscriptionLocation.uploadStaging(applicationSupport: support)
        queueFile = MacTranscriptionLocation.deletionQueue(applicationSupport: support)
        for context in ["business", "personal"] {
            try fm.createDirectory(at: root.appendingPathComponent(context, isDirectory: true),
                                   withIntermediateDirectories: true)
        }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        deletions = EarmarkDeletionQueue(fileURL: queueFile, clock: clock,
                                         logger: AppLogger(category: "test", sink: sink))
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

    /// A layout for transcribers built afterwards, in place of the standard one over `root`.
    var layoutOverride: MeetingsLayout? {
        get { lock.withLock { layoutValue } }
        set { lock.withLock { layoutValue = newValue } }
    }

    var rootAvailable: Bool {
        get { lock.withLock { isRootAvailable } }
        set { lock.withLock { isRootAvailable = newValue } }
    }

    var settings: EarshotSettings {
        get { lock.withLock { currentSettings } }
        set { lock.withLock { currentSettings = newValue } }
    }

    /// Replaces the fake transport for transcribers built afterwards (a gated one, say).
    var overrideTransport: (any HTTPTransport)? {
        get { lock.withLock { otherTransport } }
        set { lock.withLock { otherTransport = newValue } }
    }

    /// Runs at each step of a transcript write, for transcribers built afterwards.
    var writeHook: (@Sendable (MacTranscriptWriteStep) -> Void)? {
        get { lock.withLock { hook } }
        set { lock.withLock { hook = newValue } }
    }

    /// Replaces link(2) for transcribers built afterwards.
    var linkFile: (@Sendable (String, String) -> Int32)? {
        get { lock.withLock { linker } }
        set { lock.withLock { linker = newValue } }
    }

    var items: [MacTranscriptionItem] { lock.withLock { itemLog } }
    var notices: [TranscriptReadyNotice] { lock.withLock { noticeLog } }

    /// The statuses recorded for one row, in order.
    func statuses(of id: String) -> [TranscriptionStatus] {
        items.filter { $0.id == id }.map(\.status)
    }

    /// The statuses recorded for a folder's row.
    func statuses(of folder: MeetingFolder) -> [TranscriptionStatus] { statuses(of: id(folder)) }

    /// The last item recorded for a row.
    func lastItem(_ folder: MeetingFolder) -> MacTranscriptionItem? {
        items.last { $0.id == id(folder) }
    }

    /// "business/<folder>", "personal/<folder>" or "<folder>".
    func id(_ folder: MeetingFolder) -> String {
        let parent = folder.url.deletingLastPathComponent().lastPathComponent
        return (parent == "business" || parent == "personal") ? parent + "/" + folder.name : folder.name
    }

    // MARK: Meetings

    private func makeFolder(context: String?, title: String?) throws -> (MeetingFolder, Date) {
        let index = lock.withLock { () -> Int in
            meetingCount += 1
            return meetingCount
        }
        let started = FakeClock.defaultStart.addingTimeInterval(Double(index) * 3600)
        let parent = context.map { root.appendingPathComponent($0, isDirectory: true) } ?? root
        return (try MeetingFolder.create(in: parent, startedAt: started, title: title, timeZone: Self.utc), started)
    }

    /// A finished call with both channels.
    @discardableResult
    func callMeeting(context: String? = "business", title: String? = "Weekly sync", nearBytes: Int = 4096,
                     farBytes: Int = 4096, format: String = "flac",
                     profile: String = MacRecorder.profile) throws -> MeetingFolder {
        let (folder, started) = try makeFolder(context: context, title: title)
        let record = MeetingRecord.newRecording(
            title: title, mode: .call, profile: profile, farDevice: "System audio", nearDevice: "Microphone",
            sampleRate: 16_000, farChannels: 1, nearChannels: 1, startedAt: started,
            endedAt: started.addingTimeInterval(60), durationSeconds: 60, stopReason: "manual",
            files: MeetingRecord.Files(farRemote: "far_remote.\(format)", nearMe: "near_me.\(format)"),
            timeZone: Self.utc)
        try folder.writeRecord(record)
        try Data(repeating: 0x6E, count: nearBytes).write(to: folder.fileURL("near_me.\(format)"))
        try Data(repeating: 0x66, count: farBytes).write(to: folder.fileURL("far_remote.\(format)"))
        return folder
    }

    /// A finished in-person recording with far-channel audio.
    @discardableResult
    func inPersonMeeting(context: String? = "business", title: String? = "Standup", farBytes: Int = 4096,
                         format: String = "flac", profile: String = MacRecorder.profile) throws -> MeetingFolder {
        let (folder, started) = try makeFolder(context: context, title: title)
        let record = MeetingRecord.newRecording(
            title: title, mode: .inPerson, profile: profile, farDevice: "Microphone", nearDevice: nil,
            sampleRate: 16_000, farChannels: 1, nearChannels: nil, startedAt: started,
            endedAt: started.addingTimeInterval(60), durationSeconds: 60, stopReason: "manual",
            files: MeetingRecord.Files(farRemote: "far_remote.\(format)"), timeZone: Self.utc)
        try folder.writeRecord(record)
        try Data(repeating: 0x66, count: farBytes).write(to: folder.fileURL("far_remote.\(format)"))
        return folder
    }

    /// A call the CLI recorded: audio and a finished record, no transcript.
    @discardableResult
    func cliMeeting(profile: String = "obsbot") throws -> MeetingFolder {
        try callMeeting(profile: profile)
    }

    /// A recording the iPhone made and shared: in person, far channel only.
    @discardableResult
    func iPhoneMeeting() throws -> MeetingFolder {
        try inPersonMeeting(profile: MeetingRecorder.profile)
    }

    // MARK: Transcriber

    func transcriber(policy: JobRunnerPolicy = JobRunnerPolicy(),
                     timeZone: TimeZone = MacTranscriberHarness.utc,
                     converter: (any UploadAudioConverting)? = nil,
                     callAudio: (any CallAudioReading)? = nil) -> MacTranscriber {
        MacTranscriber(environment: MacTranscriberEnvironment(
            layout: { [self] in rootAvailable ? (layoutOverride ?? .standard(root)) : nil },
            stagingDirectory: staging, clock: clock, timeZone: timeZone, policy: policy,
            logger: AppLogger(category: "test", sink: sink),
            makeClient: { [self] in
                guard configured else { return nil }
                return EarmarkClient(endpoint: TestEnv.endpoint, token: token,
                                     transport: overrideTransport ?? transport)
            },
            settings: { [self] in settings },
            notify: { [self] notice in lock.withLock { noticeLog.append(notice) } },
            itemChanged: { [self] item in lock.withLock { itemLog.append(item) } },
            deletions: deletions, writeHook: { [self] step in writeHook?(step) },
            linkFile: linkFile, converter: converter ?? NoUploadConverter(),
            callAudio: callAudio ?? FakeCallAudio(),
            warmSummaryModel: { [self] trigger in
                if let handler = warmOverride { handler(trigger) } else { warms.record(trigger) }
            }))
    }

    // MARK: State and requests

    func state(_ folder: MeetingFolder, slot: String) -> JobState? {
        try? MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: slot)).load()
    }

    func callState(_ folder: MeetingFolder) -> JobState? { state(folder, slot: "call") }
    func farState(_ folder: MeetingFolder) -> JobState? { state(folder, slot: "far") }

    /// The folder's .earmark.json as a dictionary; nil when absent.
    func earmarkFile(_ folder: MeetingFolder) -> [String: Any]? {
        guard let data = try? Data(contentsOf: folder.fileURL(".earmark.json")) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func exists(_ folder: MeetingFolder, _ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.fileURL(name).path)
    }

    /// The names in a folder, sorted.
    func listing(_ folder: MeetingFolder) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted()
    }

    /// "METHOD /path" for each request, in order.
    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }

    /// The request key a call meeting has now (the mix key), for the harness settings (or `override`).
    func callKey(_ folder: MeetingFolder, settings override: EarshotSettings? = nil) throws -> String {
        let used = override ?? settings
        let near = try #require(folder.audio(.near))
        let far = try #require(folder.audio(.far))
        return try MixCallJob(near: near, far: far,
                              options: CallOptions(initialPrompt: used.glossary, language: used.language),
                              stagingDirectory: staging, reader: NoCallAudioReader()).requestKey()
    }

    /// The key a call sent the old way (before step 24o) has: `call|...|true`.
    func oldCallKey(_ folder: MeetingFolder, settings override: EarshotSettings? = nil) throws -> String {
        let used = override ?? settings
        let near = try #require(folder.audio(.near))
        let far = try #require(folder.audio(.far))
        return try CallJob(near: near, far: far,
                           options: CallOptions(initialPrompt: used.glossary, language: used.language),
                           stagingDirectory: staging).requestKey()
    }

    /// The request key a single-channel meeting has now.
    func farKey(_ folder: MeetingFolder, settings override: EarshotSettings? = nil) throws -> String {
        let used = override ?? settings
        let far = try #require(folder.audio(.far))
        return try TranscriptionJob(
            audio: far, options: TranscriptionOptions(initialPrompt: used.glossary, language: used.language),
            stagingDirectory: staging).requestKey()
    }

    /// Saves a state in `slot` with the given key.
    func save(_ folder: MeetingFolder, slot: String, key: String, phase: JobPhase,
              jobID: JobID? = TestEnv.jobID, failure: JobFailure? = nil) throws {
        let id = phase == .submitting || phase == .failed ? nil : jobID
        try MeetingJobStateFile(folder: folder.url, slot: .transcription(channel: slot)).save(
            JobState(key: key, phase: phase, jobID: id, startedAt: FakeClock.defaultStart, failure: failure))
    }

    // MARK: Scripts

    /// whoami 1.3, accepted, job done, the example call transcript, DELETE.
    func scriptCallDone(id: JobID = TestEnv.jobID) throws {
        transport.enqueue(CallScript.whoami("1.3"))
        transport.enqueue(JobScript.accepted(id))
        transport.enqueue(CallScript.job(id, "done"))
        transport.enqueue(try CallScript.transcript(id))
        transport.enqueue(JobScript.deleted(id))
    }

    /// accepted, job done, the transcript, DELETE.
    func scriptSingleDone(id: JobID = TestEnv.jobID, texts: [String] = ["hello", "world"]) {
        transport.enqueue(JobScript.accepted(id))
        transport.enqueue(JobScript.job(id, "done"))
        transport.enqueue(JobScript.transcript(id, texts: texts))
        transport.enqueue(JobScript.deleted(id))
    }

    /// A call answer with the given channels skipped (`silent (peak -91.0 dB)`).
    func callTranscript(id: JobID = TestEnv.jobID, nearSkipped: Bool = false,
                        farSkipped: Bool = false) -> HTTPResponse {
        func channel(_ skipped: Bool) -> [String: Any] {
            if skipped {
                return ["status": "skipped", "reason": "silent (peak -91.0 dB)", "peak_dbfs": -91.0]
            }
            return ["status": "transcribed", "reason": NSNull(), "language": "en", "duration_s": 8.0,
                    "peak_dbfs": -6.0]
        }
        var segments: [[String: Any]] = []
        if !nearSkipped { segments.append(["start": 0.0, "end": 2.0, "text": "near words", "channel": "near"]) }
        if !farSkipped { segments.append(["start": 3.0, "end": 5.0, "text": "far words", "channel": "far"]) }
        let object: [String: Any] = [
            "job_id": id.rawValue, "language": "en", "duration_s": 8.0, "segments": segments,
            "warnings": [String](), "channels": ["near": channel(nearSkipped), "far": channel(farSkipped)],
            "harmonize": ["enabled": true, "dropped": 0],
        ]
        return .json(200, JobScript.body(object))
    }

    /// Runs a pass and waits until every task is done.
    func settle(_ transcriber: MacTranscriber) async {
        await transcriber.runPass()
        await transcriber.waitForIdle()
    }

    /// The request bodies' multipart part names, for the request at `index`.
    func partNames(ofRequestAt index: Int) throws -> [String] {
        try parts(ofRequestAt: index).map(\.name)
    }

    func parts(ofRequestAt index: Int) throws -> [MultipartParser.Part] {
        let sent = transport.sent[index]
        let contentType = try #require(sent.request.headers["Content-Type"])
        let body = try #require(sent.body)
        return try MultipartParser.parse(body, contentType: contentType)
    }

    func partText(_ name: String, ofRequestAt index: Int) throws -> String? {
        let found = try parts(ofRequestAt: index).first { $0.name == name }
        return found.map { String(decoding: $0.body, as: UTF8.self) }
    }

    /// The index of the first request that is "METHOD /path".
    func indexOfRequest(_ call: String) -> Int? { calls.firstIndex(of: call) }
}

/// A counter for handlers, which run on whichever thread sends.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    /// Increments and returns the new count.
    @discardableResult
    func bump(_ name: String) -> Int {
        lock.withLock {
            counts[name, default: 0] += 1
            return counts[name] ?? 0
        }
    }

    func count(_ name: String) -> Int { lock.withLock { counts[name] ?? 0 } }
}
