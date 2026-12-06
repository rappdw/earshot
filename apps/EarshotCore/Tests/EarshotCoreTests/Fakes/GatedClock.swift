import Foundation
import EarshotCore

/// A Clock whose sleeps wait until the test opens the gate, or the sleeping
/// task is cancelled (then CancellationError). No real sleeps.
final class GatedClock: Clock, @unchecked Sendable {
    private struct Held {
        let id: UUID
        let seconds: TimeInterval
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var current: Date
    private var isOpen = false
    private var held: [Held] = []
    private var recorded: [TimeInterval] = []

    init(start: Date = FakeClock.defaultStart) { current = start }

    func now() -> Date { lock.withLock { current } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }

    var sleeps: [TimeInterval] { lock.withLock { recorded } }

    func sleep(seconds: TimeInterval) async throws {
        lock.withLock { recorded.append(seconds) }
        try Task.checkCancellation()
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let passes: Bool = lock.withLock {
                    if isOpen { return true }
                    held.append(Held(id: id, seconds: seconds, continuation: continuation))
                    return false
                }
                if passes {
                    continuation.resume()
                } else if Task.isCancelled {
                    cancelHeld(id)
                }
            }
        } onCancel: {
            cancelHeld(id)
        }
        if seconds.isFinite && seconds > 0 { advance(by: seconds) }
    }

    private func cancelHeld(_ id: UUID) {
        let found: Held? = lock.withLock {
            guard let index = held.firstIndex(where: { $0.id == id }) else { return nil }
            return held.remove(at: index)
        }
        found?.continuation.resume(throwing: CancellationError())
    }

    /// Opens the gate for good: wakes every held sleep, later sleeps return at once.
    func open() {
        let waiting: [Held] = lock.withLock {
            isOpen = true
            let all = held
            held = []
            return all
        }
        for item in waiting { item.continuation.resume() }
    }
}
