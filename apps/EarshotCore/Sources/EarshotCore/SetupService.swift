import Foundation

public enum StoredTokenState: Sendable, Equatable {
    case present
    case absent
    case unreadable(TokenStoreError)

    /// Blocks (Keychain): call off the main actor. The token is read and
    /// dropped. A failure that is not a TokenStoreError becomes status 0.
    public static func read(from store: any TokenStore) -> StoredTokenState {
        do {
            return try store.read() == nil ? .absent : .present
        } catch let error as TokenStoreError {
            return .unreadable(error)
        } catch {
            return .unreadable(TokenStoreError(operation: .read, status: 0))
        }
    }
}

/// Runs the setup check and the writes of a save.
public struct SetupService: Sendable {
    private let transport: any HTTPTransport
    private let tokenStore: any TokenStore
    private let makeProbeID: @Sendable () -> JobID

    public init(transport: any HTTPTransport, tokenStore: any TokenStore,
                makeProbeID: @escaping @Sendable () -> JobID = ConnectionCheck.randomProbeID) {
        self.transport = transport
        self.tokenStore = tokenStore
        self.makeProbeID = makeProbeID
    }

    /// Throws only CancellationError. A stored token that is missing or
    /// unreadable fails before any request.
    public func check(_ request: SetupCheckRequest) async throws -> Result<ConnectionInfo, SetupIssue> {
        let token: EarmarkToken
        switch request.token {
        case .entered(let entered):
            token = entered
        case .stored:
            do {
                guard let stored = try tokenStore.read() else { return .failure(.token(.empty)) }
                token = stored
            } catch let error as TokenStoreError {
                return .failure(.keychain(error))
            } catch {
                return .failure(.keychain(TokenStoreError(operation: .read, status: 0)))
            }
        }
        let check = ConnectionCheck(transport: transport, makeProbeID: makeProbeID)
        switch try await check.run(endpoint: request.endpoint, token: token) {
        case .accepted(let info): return .success(info)
        case .failed(let failure): return .failure(.connection(failure))
        }
    }

    /// Saves an entered token; a stored one is left alone. Throws
    /// SetupIssue.keychain only.
    public func storeToken(for request: SetupCheckRequest) async throws {
        guard case .entered(let token) = request.token else { return }
        do {
            try tokenStore.save(token)
        } catch let error as TokenStoreError {
            throw SetupIssue.keychain(error)
        } catch {
            throw SetupIssue.keychain(TokenStoreError(operation: .save, status: 0))
        }
    }

    /// The bookmark (when given) first, then the server URL. No token.
    public static func storePreferences(endpoint: EarmarkEndpoint, meetingsFolderBookmark: Data?,
                                        in preferences: any PreferenceStore) {
        if let meetingsFolderBookmark {
            preferences.set(meetingsFolderBookmark, forKey: PreferenceKey.meetingsFolderBookmark)
        }
        preferences.set(endpoint.description, forKey: PreferenceKey.serverURL)
    }
}
