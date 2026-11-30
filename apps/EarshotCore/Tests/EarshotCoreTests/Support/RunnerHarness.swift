import Foundation
import EarshotCore

/// A temp folder with an audio file, fakes and runner builders.
final class RunnerHarness: @unchecked Sendable {
    let dir: URL
    let audio: URL
    let staging: URL
    let transport = FakeTransport()
    let clock = FakeClock()
    let store: FakeJobStateStore
    static let audioModified = Date(timeIntervalSince1970: 1_795_856_400.75)

    init(saved: JobState? = nil) throws {
        dir = try RepoFiles.temporaryDirectory()
        staging = dir.appendingPathComponent("staging")
        audio = try TestEnv.writeAudio(Data("not really flac".utf8), named: "far_remote.flac", in: dir)
        try FileManager.default.setAttributes([.modificationDate: Self.audioModified], ofItemAtPath: audio.path)
        store = FakeJobStateStore(saved)
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    var client: EarmarkClient { TestEnv.client(transport) }

    func transcriptionRunner(options: TranscriptionOptions = TranscriptionOptions(),
                             policy: JobRunnerPolicy = JobRunnerPolicy(),
                             audio: URL? = nil,
                             store: (any JobStateStore)? = nil) -> JobRunner<TranscriptionJob> {
        JobRunner(spec: TranscriptionJob(audio: audio ?? self.audio, options: options, stagingDirectory: staging),
                  client: client, clock: clock, store: store ?? self.store, policy: policy)
    }

    func summaryRunner(transcript: String = "[00:00:01] YOU: hello\n",
                       instructions: String = SummaryInstructions.default,
                       policy: JobRunnerPolicy = JobRunnerPolicy(),
                       store: (any JobStateStore)? = nil) -> JobRunner<SummaryJob> {
        JobRunner(spec: SummaryJob(transcript: transcript, instructions: instructions),
                  client: client, clock: clock, store: store ?? self.store, policy: policy)
    }

    func transcriptionKey(_ options: TranscriptionOptions = TranscriptionOptions()) -> String {
        try! TranscriptionJob(audio: audio, options: options, stagingDirectory: staging).requestKey()
    }

    func summaryKey(transcript: String = "[00:00:01] YOU: hello\n",
                    instructions: String = SummaryInstructions.default) -> String {
        try! SummaryJob(transcript: transcript, instructions: instructions).requestKey()
    }

    /// A transcription state with this harness's key.
    func state(_ phase: JobPhase, jobID: JobID? = TestEnv.jobID, options: TranscriptionOptions = TranscriptionOptions(),
               startedAt: Date? = FakeClock.defaultStart, resubmits: Int = 0,
               failure: JobFailure? = nil) -> JobState {
        JobState(key: transcriptionKey(options), phase: phase, jobID: phase == .submitting || phase == .failed ? nil : jobID,
                 startedAt: startedAt, submittedAt: nil, resubmits: resubmits, failure: failure)
    }

    func summaryState(_ phase: JobPhase, jobID: JobID? = TestEnv.jobID, resubmits: Int = 0) -> JobState {
        JobState(key: summaryKey(), phase: phase, jobID: phase == .submitting ? nil : jobID,
                 startedAt: FakeClock.defaultStart, resubmits: resubmits)
    }

    /// POST requests sent.
    var uploads: Int { transport.requests.filter { $0.method == .post }.count }

    /// "METHOD /path" for each request, in order.
    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }

    func calls(_ method: HTTPMethod) -> [String] {
        transport.requests.filter { $0.method == method }.map { $0.url.path }
    }

    func useHappyServer(kind: String = "transcription", killAtRequest: Int? = nil) {
        let server = JobScript.Happy(kind: kind, killAtRequest: killAtRequest)
        transport.setHandler { try server.handle($0) }
    }

    /// Enqueues no-response failures.
    func enqueueNoResponse(_ count: Int = 1) {
        for _ in 0..<count { transport.enqueue(failure: URLError(.notConnectedToInternet)) }
    }
}
