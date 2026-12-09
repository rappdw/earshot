#if DEBUG
import EarshotCore
import Foundation

/// In-memory TokenStore for tests. App test code cannot name EarshotCore
/// types, so the fake lives here, in Debug builds only.
final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var text: String?
    private let readFailure: Int32?
    private let saveFailure: Int32?
    private var saves = 0

    init(storedText: String? = nil, readFailure: Int32? = nil, saveFailure: Int32? = nil) {
        self.text = storedText
        self.readFailure = readFailure
        self.saveFailure = saveFailure
    }

    /// The token text, for test assertions only.
    var storedText: String? { lock.withLock { text } }
    var saveCount: Int { lock.withLock { saves } }

    func read() throws -> EarmarkToken? {
        try lock.withLock {
            if let readFailure { throw TokenStoreError(operation: .read, status: readFailure) }
            return text.flatMap { EarmarkToken($0) }
        }
    }

    func save(_ token: EarmarkToken) throws {
        try lock.withLock {
            if let saveFailure { throw TokenStoreError(operation: .save, status: saveFailure) }
            saves += 1
            text = token.withSecret { $0 }
        }
    }

    func delete() throws {
        lock.withLock { text = nil }
    }
}

extension AppServices {
    #if os(macOS)
    /// The real URLSession transport with the given URLProtocol classes (the
    /// tests pass StubURLProtocol), the given store and defaults. With no
    /// `contextFolders`, the context folders are kept in `defaults`.
    static func testing(protocolClasses: [AnyClass], defaults: UserDefaults,
                        tokenStore: MemoryTokenStore, contextFolders: ContextFolderAccess? = nil) -> AppServices {
        let transport = URLSessionTransport(protocolClasses: protocolClasses)
        return AppServices(transport: transport, tokenStore: tokenStore, preferences: defaults,
                           meetingsFolder: MeetingsFolderAccess(preferences: defaults),
                           contextFolders: contextFolders)
    }
    #else
    /// The real URLSession transport with the given URLProtocol classes (the
    /// tests pass StubURLProtocol), the given store and defaults.
    static func testing(protocolClasses: [AnyClass], defaults: UserDefaults,
                        tokenStore: MemoryTokenStore) -> AppServices {
        let transport = URLSessionTransport(protocolClasses: protocolClasses)
        return AppServices(transport: transport, tokenStore: tokenStore, preferences: defaults)
    }
    #endif
}

extension AppServices {
    /// For PreferencesPlacementTests (tests cannot name PreferenceStore).
    var preferencesAreUserDefaults: Bool { preferences is UserDefaults }
}

extension AppModel {
    /// Sends GET `url` through earmarkTransport, with a Bearer header when
    /// `token` is given. Returns the status, or nil when nothing came back.
    func sendForTesting(url: URL, token: String?) async -> Int? {
        var headers = HTTPHeaders()
        if let token { headers["Authorization"] = "Bearer \(token)" }
        let request = HTTPRequest(method: .get, url: url, headers: headers)
        return try? await earmarkTransport.send(request).status
    }
}

extension AppModel {
    /// makeSetupModel(mode:) by the mode's raw value ("firstRun",
    /// "replaceToken", "changeServer"), since tests cannot name SetupMode.
    func makeSetupModelForTesting(modeName: String) -> SetupViewModel {
        makeSetupModel(mode: SetupMode(rawValue: modeName))
    }
}

extension SetupViewModel {
    /// A model for the mode with the given raw value and no notice.
    static func forTesting(modeName: String, services: AppServices, hasStoredToken: Bool,
                           onSaved: @escaping @MainActor () async -> Void) -> SetupViewModel {
        SetupViewModel(mode: SetupMode(rawValue: modeName) ?? .firstRun, services: services, notice: nil,
                       hasStoredToken: hasStoredToken, onSaved: onSaved)
    }

    /// As if a setup link arrived while this screen is showing.
    func useLinkedAddressForTesting(_ text: String) {
        if let endpoint = EarmarkEndpoint(string: text) { useLinkedAddress(endpoint) }
    }

    /// As if the folder panel returned this folder.
    func chooseMeetingsFolderForTesting(path: String, bookmark: Data) {
        applyChosenFolder(path: path, bookmark: bookmark)
    }
}

#if os(macOS)
extension SettingsViewModel {
    /// As if the panel returned `folder` for the context ("business" or "personal").
    func chooseContextFolderForTesting(_ contextName: String, folder: URL) {
        applyContextFolder(folder, contextName: contextName)
    }

    /// As if the meetings folder panel returned `url` with this bookmark.
    func chooseMeetingsFolderForTesting(url: URL, bookmark: Data) {
        applyMeetingsFolder(.chosen(url: url, path: "", bookmark: bookmark))
    }
}
#endif
#endif
