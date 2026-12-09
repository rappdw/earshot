import EarshotCore
import Foundation

extension AppPlatform {
    static var current: AppPlatform {
        #if os(iOS)
        return .iPhone
        #else
        return .mac
        #endif
    }
}

/// What the screens reach the outside world through. Tests build one with
/// fakes (DebugSupport.swift).
@MainActor
struct AppServices {
    let platform: AppPlatform
    /// The plain transport. The setup check uses it directly, so its 401 is
    /// shown on the setup screen. Later clients use AppModel.earmarkTransport.
    let transport: any HTTPTransport
    let tokenStore: any TokenStore
    let preferences: any PreferenceStore
    #if os(macOS)
    let meetingsFolder: MeetingsFolderAccess
    /// The folders chosen for Business and Personal.
    let contextFolders: ContextFolderAccess
    #endif

    #if os(macOS)
    init(transport: any HTTPTransport, tokenStore: any TokenStore, preferences: any PreferenceStore,
         meetingsFolder: MeetingsFolderAccess, contextFolders: ContextFolderAccess? = nil) {
        self.platform = .current
        self.transport = transport
        self.tokenStore = tokenStore
        self.preferences = preferences
        self.meetingsFolder = meetingsFolder
        self.contextFolders = contextFolders ?? ContextFolderAccess(preferences: preferences)
    }

    /// The meetings folder as held now, with the context folders as last
    /// resolved. Resolves nothing. nil when there is no meetings folder.
    func layout() -> MeetingsLayout? {
        guard let folder = meetingsFolder.current else { return nil }
        return contextFolders.layout(meetingsFolder: folder)
    }

    /// Resolves the context folders again (not the meetings folder), then layout().
    func contextLayout() -> MeetingsLayout? {
        guard meetingsFolder.current != nil else { return nil }
        contextFolders.resolve()
        return layout()
    }

    /// Resolves the meetings folder again, then the context folders, then the
    /// layout over that folder. nil when the meetings folder is not usable.
    func usableLayout() -> MeetingsLayout? {
        guard let root = meetingsFolder.usableRoot() else { return nil }
        contextFolders.resolve()
        return contextFolders.layout(meetingsFolder: root)
    }
    #else
    init(transport: any HTTPTransport, tokenStore: any TokenStore, preferences: any PreferenceStore) {
        self.platform = .current
        self.transport = transport
        self.tokenStore = tokenStore
        self.preferences = preferences
    }
    #endif

    static func live() -> AppServices {
        #if os(macOS)
        let defaults = UserDefaults.standard
        return AppServices(transport: URLSessionTransport(), tokenStore: KeychainTokenStore(),
                           preferences: defaults, meetingsFolder: MeetingsFolderAccess(preferences: defaults))
        #else
        return AppServices(transport: URLSessionTransport(), tokenStore: KeychainTokenStore(),
                           preferences: PhonePreferences.shared)
        #endif
    }
}
