import Foundation
import EarshotCore

/// A JobStateStore in memory that records what happens to it.
final class FakeJobStateStore: JobStateStore, @unchecked Sendable {
    struct Killed: Error {}

    private let lock = NSLock()
    private var stored: JobState?
    private var saved: [JobState] = []
    private var clears = 0
    private var loads = 0
    private var saveCalls = 0
    private var failures: [Int: any Error] = [:]

    init(_ initial: JobState? = nil) { stored = initial }

    /// What load() returns.
    var current: JobState? { lock.withLock { stored } }
    /// Every successful save, in order.
    var saves: [JobState] { lock.withLock { saved } }
    var clearCount: Int { lock.withLock { clears } }
    var loadCount: Int { lock.withLock { loads } }

    /// The nth save call from now (1-based, counting failed ones) throws
    /// `error` without changing `current`.
    func failSave(atCall n: Int, with error: any Error = Killed()) {
        lock.withLock { failures[saveCalls + n] = error }
    }

    func load() throws -> JobState? {
        lock.withLock { loads += 1; return stored }
    }

    func save(_ state: JobState) throws {
        try lock.withLock {
            saveCalls += 1
            if let error = failures[saveCalls] { throw error }
            stored = state
            saved.append(state)
        }
    }

    func clear() throws {
        lock.withLock { clears += 1; stored = nil }
    }
}
