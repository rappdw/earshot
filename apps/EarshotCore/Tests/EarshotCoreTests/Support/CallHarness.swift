import Foundation
import EarshotCore

/// A temp folder with the two channel files, fakes and runner builders for a call.
final class CallHarness: @unchecked Sendable {
    let dir: URL
    let near: URL
    let far: URL
    let staging: URL
    let transport = FakeTransport()
    let clock = FakeClock()
    let store: FakeJobStateStore
    static let modified = Date(timeIntervalSince1970: 1_795_856_400)

    init(saved: JobState? = nil) throws {
        dir = try RepoFiles.temporaryDirectory()
        staging = dir.appendingPathComponent("staging")
        near = try TestEnv.writeAudio(Data(repeating: 0x6E, count: 2048), named: "near_me.flac", in: dir)
        far = try TestEnv.writeAudio(Data(repeating: 0x66, count: 4096), named: "far_remote.flac", in: dir)
        for url in [near, far] {
            try FileManager.default.setAttributes([.modificationDate: Self.modified], ofItemAtPath: url.path)
        }
        store = FakeJobStateStore(saved)
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    var client: EarmarkClient { TestEnv.client(transport) }

    func job(_ options: CallOptions = CallOptions()) -> CallJob {
        CallJob(near: near, far: far, options: options, stagingDirectory: staging)
    }

    func runner(options: CallOptions = CallOptions(), policy: JobRunnerPolicy = JobRunnerPolicy(),
                store: (any JobStateStore)? = nil) -> JobRunner<CallJob> {
        JobRunner(spec: job(options), client: client, clock: clock, store: store ?? self.store, policy: policy)
    }

    func key(_ options: CallOptions = CallOptions()) -> String { try! job(options).requestKey() }

    func state(_ phase: JobPhase, jobID: JobID? = TestEnv.jobID, options: CallOptions = CallOptions(),
               resubmits: Int = 0, failure: JobFailure? = nil) -> JobState {
        JobState(key: key(options), phase: phase,
                 jobID: phase == .submitting || phase == .failed ? nil : jobID,
                 startedAt: FakeClock.defaultStart, submittedAt: nil, resubmits: resubmits, failure: failure)
    }

    func useHappyServer(killAtRequest: Int? = nil) {
        let server = CallScript.Happy(killAtRequest: killAtRequest)
        transport.setHandler { try server.handle($0) }
    }

    /// "METHOD /path" for each request, in order.
    var calls: [String] { transport.requests.map { "\($0.method.rawValue) \($0.url.path)" } }

    /// Contents of the staging directory; [] when absent.
    var stagingFiles: [String] { TestEnv.contents(staging) }
}
