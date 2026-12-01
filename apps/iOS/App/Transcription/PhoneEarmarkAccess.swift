import EarshotCore
import Foundation

/// The stored server address and token, as the phone's earmark clients read them.
enum PhoneEarmarkAccess {
    /// nil when no server or no token is stored. Called off the main actor, since the Keychain read blocks.
    nonisolated static func makeClient(transport: any HTTPTransport) -> EarmarkClient? {
        guard let endpoint = StoredConfiguration.endpoint(in: PhonePreferences.shared),
              let token = try? KeychainTokenStore().read() else { return nil }
        return EarmarkClient(endpoint: endpoint, token: token, transport: transport)
    }

    nonisolated static func currentSettings() -> EarshotSettings {
        StoredConfiguration.settings(in: PhonePreferences.shared)
    }
}
