import Foundation
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

/// Canned earmark answers for the stub.
enum StubScript {
    /// The healthy script: /healthz answers ok and /v1/whoami answers.
    static let healthy: StubURLProtocol.Handler = { request in
        switch request.url.path {
        case "/healthz":
            return .answer(status: 200, headers: ["Content-Type": "application/json"],
                           body: Data("{\"status\": \"ok\"}".utf8))
        case "/v1/whoami":
            return .answer(status: 200, headers: ["Content-Type": "application/json"],
                           body: Data("{\"label\": \"alex\", \"api_version\": \"1.3\"}".utf8))
        default:
            return .answer(status: 404)
        }
    }
}

/// A stub earmark host, a throwaway defaults suite and an in-memory token
/// store, wired into AppServices. Call `tearDown()` at the end of the test.
@MainActor
final class TestServices {
    static let tokenText = "test-token-not-real-0001"
    static let serverKey = "earshot.server-url"
    static let settingsKey = "earshot.settings"
    static let bookmarkKey = "earshot.meetings-folder-bookmark"

    let host: String
    let suiteName: String
    let defaults: UserDefaults
    let tokenStore: MemoryTokenStore
    let services: AppServices

    var baseURL: String { "https://\(host)" }

    init(storedToken: String? = nil, readFailure: Int32? = nil, saveFailure: Int32? = nil,
         handler: @escaping StubURLProtocol.Handler = StubScript.healthy) {
        let unique = UUID().uuidString.lowercased()
        host = "t\(unique.prefix(8)).earmark.example.invalid"
        suiteName = "earshot.tests.\(unique)"
        defaults = UserDefaults(suiteName: suiteName)!
        tokenStore = MemoryTokenStore(storedText: storedToken, readFailure: readFailure, saveFailure: saveFailure)
        _ = StubURLProtocol.register(host: host, handler: handler)
        services = AppServices.testing(protocolClasses: [StubURLProtocol.self], defaults: defaults,
                                       tokenStore: tokenStore)
    }

    func tearDown() {
        StubURLProtocol.unregister(host: host)
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// "GET /path" for each request the stub saw, in order.
    var requestLines: [String] {
        StubURLProtocol.requests(host: host).map { "\($0.method) \($0.url.path)" }
    }

    var stubRequests: [StubURLProtocol.Recorded] { StubURLProtocol.requests(host: host) }

    /// Every value in the suite's own domain as text, strings and data alike.
    var storedValuesAsText: [String] {
        (defaults.persistentDomain(forName: suiteName) ?? [:]).values.map { value in
            if let text = value as? String { return text }
            if let data = value as? Data { return String(decoding: data, as: UTF8.self) }
            return "\(value)"
        }
    }

    var storedKeys: Set<String> {
        Set((defaults.persistentDomain(forName: suiteName) ?? [:]).keys)
    }

    func storeServer() {
        defaults.set(baseURL, forKey: Self.serverKey)
    }
}

/// Counts calls to a @MainActor callback.
@MainActor
final class CallCounter {
    private(set) var count = 0
    func bump() { count += 1 }
}
