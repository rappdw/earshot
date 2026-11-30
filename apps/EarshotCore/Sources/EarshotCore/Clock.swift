import Foundation

/// Wall-clock time and waiting. EarshotCore never calls Date() or Task.sleep
/// directly; it asks a Clock, so tests can pass FakeClock.
public protocol Clock: Sendable {
    func now() -> Date
    /// Waits for `seconds`. Throws CancellationError if the task is cancelled,
    /// before or during the wait. Zero, negative and non-finite values do not wait.
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemClock: Clock {
    public init() {}

    public func now() -> Date { Date() }

    public func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        guard seconds.isFinite && seconds > 0 else { return }
        try await Task.sleep(for: .seconds(seconds))
    }
}
