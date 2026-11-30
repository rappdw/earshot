import Foundation
import EarshotCore

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [JobProgress] = []

    func record(_ p: JobProgress) { lock.withLock { recorded.append(p) } }
    var events: [JobProgress] { lock.withLock { recorded } }
    /// Consecutive duplicates kept.
    var phases: [JobPhase] { events.map(\.phase) }
    /// A callback for run(progress:) and finish(progress:).
    var callback: @Sendable (JobProgress) -> Void { { [self] in record($0) } }
}
