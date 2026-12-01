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
    #endif

    #if os(macOS)
    init(transport: any HTTPTransport, tokenStore: any TokenStore, preferences: any PreferenceStore,
         meetingsFolder: MeetingsFolderAccess) {
        self.platform = .current
        self.transport = transport
        self.tokenStore = tokenStore
        self.preferences = preferences
        self.meetingsFolder = meetingsFolder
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
