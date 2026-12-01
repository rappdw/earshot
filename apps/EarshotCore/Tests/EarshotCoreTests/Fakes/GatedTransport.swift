import Foundation
import EarshotCore

/// An HTTPTransport that holds every request until a test releases it, or the
/// sending task is cancelled (then the request throws CancellationError). No
/// sleeps: `waitForRequest()` resumes once a request is held.
final class GatedTransport: HTTPTransport, @unchecked Sendable {
    private struct Held {
        let id: UUID
        let continuation: CheckedContinuation<HTTPResponse, any Error>
    }

    private let lock = NSLock()
    private var log: [HTTPRequest] = []
    private var held: [Held] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init() {}

    /// Every request sent, in order, held or not.
    var requests: [HTTPRequest] { lock.withLock { log } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let id = UUID()
        lock.withLock { log.append(request) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HTTPResponse, any Error>) in
                let toWake: [CheckedContinuation<Void, Never>] = lock.withLock {
                    held.append(Held(id: id, continuation: continuation))
                    let waiting = waiters
                    waiters = []
                    return waiting
                }
                for waiter in toWake { waiter.resume() }
                // Cancelled before the handler could find this request: end it here.
                if Task.isCancelled { cancelHeld(id) }
            }
        } onCancel: {
            cancelHeld(id)
        }
    }

    private func cancelHeld(_ id: UUID) {
        let found: Held? = lock.withLock {
            guard let index = held.firstIndex(where: { $0.id == id }) else { return nil }
            return held.remove(at: index)
        }
        found?.continuation.resume(throwing: CancellationError())
    }

    /// Returns once at least one request is held.
    func waitForRequest() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let ready: Bool = lock.withLock {
                if !held.isEmpty { return true }
                waiters.append(continuation)
                return false
            }
            if ready { continuation.resume() }
        }
    }

    /// Answers the oldest held request.
    func release(with response: HTTPResponse) {
        let found: Held? = lock.withLock { held.isEmpty ? nil : held.removeFirst() }
        found?.continuation.resume(returning: response)
    }
}
