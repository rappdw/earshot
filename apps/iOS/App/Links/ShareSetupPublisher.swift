import EarshotCore
import Foundation

/// Keeps the share setup (earmark's address and the options Add Link sends) in a device-only
/// Keychain item the share extension reads. The token is never touched here (DESIGN 4.5).
enum ShareSetupPublisher {
    /// Reads the stored item, applies ShareSetup.action, writes or deletes. Blocks: call off the
    /// main actor. Errors are logged and otherwise ignored.
    nonisolated static func sync(ready: Bool?, item: KeychainItem = .shareSetup,
                                 preferences: FilePreferenceStore = PhonePreferences.shared) {
        do {
            let action = ShareSetup.action(ready: ready,
                                           endpoint: StoredConfiguration.endpoint(in: preferences),
                                           settings: StoredConfiguration.settings(in: preferences),
                                           stored: try item.read())
            switch action {
            case .leave: break
            case .write(let data): try item.write(data)
            case .remove: try item.delete()
            }
        } catch {
            AppLogger.app("share").error("share setup could not be written")
        }
    }
}
