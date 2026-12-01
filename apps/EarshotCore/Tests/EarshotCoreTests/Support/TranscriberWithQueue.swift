import Foundation
import EarshotCore

/// Records the statuses a transcriber built by `PhoneHarness.transcriber(transport:deletions:)` reports.
final class TranscriberStatusLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(folder: String, status: TranscriptionStatus)] = []

    func record(_ folder: String, _ status: TranscriptionStatus) { lock.withLock { recorded.append((folder, status)) } }

    /// Yields until the folder's log holds `status` (bounded); false when it never does.
    func waitForStatus(_ status: TranscriptionStatus, of folder: MeetingFolder) async -> Bool {
        for _ in 0..<1_000_000 {
            if statuses(of: folder).contains(status) { return true }
            await Task.yield()
        }
        return false
    }

    func statuses(of folder: MeetingFolder) -> [TranscriptionStatus] {
        lock.withLock { recorded.filter { $0.folder == folder.name }.map(\.status) }
    }
}

extension PhoneHarness {
    /// The harness's transcriber with its own transport (a gated one, say) and a deletion queue.
    func transcriber(transport: any HTTPTransport, deletions: EarmarkDeletionQueue?,
                     log: TranscriberStatusLog = TranscriberStatusLog()) -> PhoneTranscriber {
        PhoneTranscriber(environment: PhoneTranscriberEnvironment(
            root: root, stagingDirectory: staging, clock: clock, timeZone: Self.utc, policy: JobRunnerPolicy(),
            logger: AppLogger(category: "test", sink: sink), uploads: uploads,
            makeClient: { [self] in
                configured ? EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport) : nil
            },
            settings: { [self] in settings },
            notify: { _ in },
            tokenRejected: { },
            statusChanged: { folder, status in log.record(folder, status) },
            deletions: deletions))
    }

    /// A deletion queue in the harness's folder, outside the meetings root.
    func deletionQueue() -> EarmarkDeletionQueue {
        EarmarkDeletionQueue(fileURL: dir.appendingPathComponent("deletions.json"), clock: clock,
                             logger: AppLogger(category: "test", sink: sink))
    }
}
