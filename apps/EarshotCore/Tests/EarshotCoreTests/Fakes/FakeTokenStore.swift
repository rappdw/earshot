import Foundation
import EarshotCore

/// A scripted token store. Records what it was asked to do.
final class FakeTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: EarmarkToken?
    private var readFailure: (any Error)?
    private var saveFailure: (any Error)?
    private var savedTokens: [EarmarkToken] = []
    private var reads = 0
    private var deletes = 0

    init(token: EarmarkToken? = nil, readFailure: (any Error)? = nil, saveFailure: (any Error)? = nil) {
        self.token = token
        self.readFailure = readFailure
        self.saveFailure = saveFailure
    }

    var saved: [EarmarkToken] { lock.withLock { savedTokens } }
    var readCount: Int { lock.withLock { reads } }
    var deleteCount: Int { lock.withLock { deletes } }

    func read() throws -> EarmarkToken? {
        try lock.withLock {
            reads += 1
            if let readFailure { throw readFailure }
            return token
        }
    }

    func save(_ token: EarmarkToken) throws {
        try lock.withLock {
            if let saveFailure { throw saveFailure }
            savedTokens.append(token)
            self.token = token
        }
    }

    func delete() throws {
        lock.withLock {
            deletes += 1
            token = nil
        }
    }
}
