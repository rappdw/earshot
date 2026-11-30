import Foundation
import EarshotCore

/// Time that moves only when told to, or when something sleeps.
final class FakeClock: Clock, @unchecked Sendable {
    /// 2026-11-28T09:00:00Z
    static let defaultStart = Date(timeIntervalSince1970: 1_795_856_400)

    private let lock = NSLock()
    private var current: Date
    private var failures: [any Error] = []
    private var recorded: [TimeInterval] = []

    /// Starts at `start`.
    init(start: Date = FakeClock.defaultStart) { current = start }

    /// The fake's current time.
    func now() -> Date { lock.withLock { current } }

    /// Records the request, then returns at once: checks cancellation, throws
    /// a scripted failure if one is queued, else advances now by `seconds`
    /// (only when finite and positive).
    func sleep(seconds: TimeInterval) async throws {
        lock.withLock { recorded.append(seconds) }
        try Task.checkCancellation()
        let failure: (any Error)? = lock.withLock { failures.isEmpty ? nil : failures.removeFirst() }
        if let failure { throw failure }
        if seconds.isFinite && seconds > 0 {
            lock.withLock { current = current.addingTimeInterval(seconds) }
        }
    }

    /// Moves time forward (or back, if negative) without recording a sleep.
    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }

    /// Sets the current time.
    func set(now: Date) { lock.withLock { current = now } }

    /// Queues an error for a coming sleep to throw. First in, first out, one per sleep.
    func failNextSleep(with error: any Error) { lock.withLock { failures.append(error) } }

    /// Every duration passed to `sleep`, in order, including zero, negative and non-finite.
    var sleeps: [TimeInterval] { lock.withLock { recorded } }
}
