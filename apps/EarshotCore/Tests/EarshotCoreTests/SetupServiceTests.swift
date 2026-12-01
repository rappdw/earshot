import Foundation
import Testing
import EarshotCore

struct SetupServiceTests {
    private typealias S = ConnectionScript

    private func service(_ transport: FakeTransport, _ store: FakeTokenStore) -> SetupService {
        SetupService(transport: transport, tokenStore: store, makeProbeID: { S.probeID })
    }

    private func healthyTransport() -> FakeTransport {
        let t = FakeTransport()
        t.enqueue(S.healthy())
        t.enqueue(CallScript.whoami("1.3"))
        return t
    }

    private func entered() -> SetupCheckRequest {
        SetupCheckRequest(endpoint: TestEnv.endpoint, token: .entered(TestEnv.token), generation: 0)
    }

    private func stored() -> SetupCheckRequest {
        SetupCheckRequest(endpoint: TestEnv.endpoint, token: .stored, generation: 0)
    }

    @Test func checkWithEnteredToken() async throws {
        let t = healthyTransport()
        let store = FakeTokenStore()
        let result = try await service(t, store).check(entered())
        guard case .success(let info) = result else { Issue.record("not accepted"); return }
        #expect(info.hasWhoami)
        #expect(S.lines(t) == ["GET /healthz", "GET /v1/whoami"])
        #expect(t.requests[0].headers["Authorization"] == nil)
        #expect(t.requests[1].headers["Authorization"] == "Bearer \(TestEnv.tokenText)")
        S.assertOnlyGets(t)
        #expect(store.readCount == 0)
        #expect(store.saved.isEmpty)
    }

    @Test func checkWithStoredToken() async throws {
        let t = healthyTransport()
        let store = FakeTokenStore(token: EarmarkToken("stored-token-not-real-0002"))
        let result = try await service(t, store).check(stored())
        guard case .success = result else { Issue.record("not accepted"); return }
        #expect(t.requests[1].headers["Authorization"] == "Bearer stored-token-not-real-0002")
        #expect(store.readCount == 1)
    }

    @Test func storedTokenMissingNeedsNoRequest() async throws {
        let t = FakeTransport()
        let result = try await service(t, FakeTokenStore()).check(stored())
        #expect(result == .failure(.token(.empty)))
        #expect(t.requests.isEmpty)
    }

    @Test func storedTokenUnreadableNeedsNoRequest() async throws {
        let t = FakeTransport()
        let error = TokenStoreError(operation: .read, status: -34018)
        let result = try await service(t, FakeTokenStore(readFailure: error)).check(stored())
        #expect(result == .failure(.keychain(error)))
        #expect(t.requests.isEmpty)
        struct Odd: Error {}
        let odd = try await service(t, FakeTokenStore(readFailure: Odd())).check(stored())
        #expect(odd == .failure(.keychain(TokenStoreError(operation: .read, status: 0))))
    }

    @Test func rejectedTokenIsConnectionFailure() async throws {
        let t = FakeTransport()
        t.enqueue(S.healthy())
        t.enqueue(.json(401, "{\"detail\": \"no\"}"))
        let result = try await service(t, FakeTokenStore()).check(entered())
        #expect(result == .failure(.connection(.tokenRejected)))
    }

    @Test func checkCancellationPropagates() async {
        let t = healthyTransport()
        let svc = service(t, FakeTokenStore())
        let request = entered()
        let task = Task<Void, any Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await svc.check(request)
        }
        let error = await task.result.asError
        #expect(error is CancellationError)
        #expect(t.requests.isEmpty)
    }

    @Test func storeTokenWritesOnlyTheStore() async throws {
        let store = FakeTokenStore()
        let prefs = MemoryPreferences()
        try await service(FakeTransport(), store).storeToken(for: entered())
        #expect(store.saved == [TestEnv.token])
        #expect(prefs.values.isEmpty)
    }

    @Test func storeTokenLeavesStoredAlone() async throws {
        let store = FakeTokenStore()
        try await service(FakeTransport(), store).storeToken(for: stored())
        #expect(store.saved.isEmpty)
    }

    @Test func storeTokenFailureIsKeychainIssue() async {
        let error = TokenStoreError(operation: .save, status: -34018)
        let svc = service(FakeTransport(), FakeTokenStore(saveFailure: error))
        let thrown = await TestEnv.thrown { try await svc.storeToken(for: entered()) }
        #expect(thrown as? SetupIssue == .keychain(error))
        struct Odd: Error {}
        let odd = service(FakeTransport(), FakeTokenStore(saveFailure: Odd()))
        let thrownOdd = await TestEnv.thrown { try await odd.storeToken(for: entered()) }
        #expect(thrownOdd as? SetupIssue == .keychain(TokenStoreError(operation: .save, status: 0)))
    }

    @Test func storePreferencesNeverWritesToken() {
        let prefs = MemoryPreferences()
        SetupService.storePreferences(endpoint: TestEnv.endpoint, meetingsFolderBookmark: Data([9, 9]), in: prefs)
        #expect(Set(prefs.values.keys) == [PreferenceKey.serverURL, PreferenceKey.meetingsFolderBookmark])
        #expect(prefs.string(forKey: PreferenceKey.serverURL) == "https://earmark.example.invalid")
        for text in prefs.allText { #expect(!text.contains(TestEnv.tokenText)) }

        let withoutFolder = MemoryPreferences()
        SetupService.storePreferences(endpoint: TestEnv.endpoint, meetingsFolderBookmark: nil, in: withoutFolder)
        #expect(Set(withoutFolder.values.keys) == [PreferenceKey.serverURL])
    }

    @Test func storePreferencesWritesBookmarkBeforeURL() {
        let prefs = OrderedPreferences()
        SetupService.storePreferences(endpoint: TestEnv.endpoint, meetingsFolderBookmark: Data([1]), in: prefs)
        #expect(prefs.order == [PreferenceKey.meetingsFolderBookmark, PreferenceKey.serverURL])

        let existing = MemoryPreferences()
        existing.set(Data([7]), forKey: PreferenceKey.meetingsFolderBookmark)
        SetupService.storePreferences(endpoint: TestEnv.endpoint, meetingsFolderBookmark: nil, in: existing)
        #expect(existing.data(forKey: PreferenceKey.meetingsFolderBookmark) == Data([7]))
    }

    @Test func storedTokenState() {
        #expect(StoredTokenState.read(from: FakeTokenStore(token: TestEnv.token)) == .present)
        #expect(StoredTokenState.read(from: FakeTokenStore()) == .absent)
        let error = TokenStoreError(operation: .read, status: -25308)
        #expect(StoredTokenState.read(from: FakeTokenStore(readFailure: error)) == .unreadable(error))
        struct Odd: Error {}
        #expect(StoredTokenState.read(from: FakeTokenStore(readFailure: Odd()))
            == .unreadable(TokenStoreError(operation: .read, status: 0)))
    }

    @Test func issueMessagesDistinct() {
        let issues: [SetupIssue] =
            ServerAddressProblem.allCases.map { .address($0) }
            + TokenProblem.allCases.map { .token($0) }
            + ConnectionFailureCases.all.map { .connection($0) }
            + [.keychain(TokenStoreError(operation: .save, status: -34018)),
               .keychain(TokenStoreError(operation: .save, status: -25308)),
               .meetingsFolderNotWritable, .meetingsFolderNotKept]
        let notices: [SetupNotice] = [
            .tokenMissing, .tokenRejected, .keychainUnavailable(TokenStoreError(operation: .read, status: -34018)),
            .meetingsFolderMissing, .meetingsFolderUnavailable,
        ]
        let messages = issues.map(\.message) + notices.map(\.message)
        #expect(Set(messages).count == messages.count)
        for message in messages {
            #expect(!message.isEmpty)
            #expect(!message.contains("\u{2014}"))
            #expect(!message.contains(TestEnv.tokenText))
            #expect(!message.contains("earmark.example.invalid"))
        }
    }
}

/// Records the order of keys written.
final class OrderedPreferences: PreferenceStore {
    private(set) var order: [String] = []
    func string(forKey defaultName: String) -> String? { nil }
    func data(forKey defaultName: String) -> Data? { nil }
    func set(_ value: Any?, forKey defaultName: String) { order.append(defaultName) }
    func removeObject(forKey defaultName: String) {}
}

private extension Result where Failure == any Error {
    var asError: (any Error)? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
