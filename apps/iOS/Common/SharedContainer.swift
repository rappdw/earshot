import EarshotCore
import Foundation

/// What the iPhone app and its share extension both read: the App Group folder for waiting
/// links and handoffs, and the Keychain item that carries the share setup (DESIGN 4.18).
/// Compiled into both targets.
enum SharedContainer {
    /// Info.plist "EarshotAppGroup"; nil when missing or still holding "$(".
    static var groupIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "EarshotAppGroup") as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    /// ShareInbox over containerURL(forSecurityApplicationGroupIdentifier:); nil when either is nil.
    static func inbox() -> ShareInbox? {
        guard let group = groupIdentifier,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return ShareInbox(folder: ShareInbox.folder(inGroupContainer: container))
    }
}

extension KeychainItem {
    /// The earmark address and the options Add Link sends, for the extension (never the token).
    /// Device-only, like the token's item, which it shares a service name with.
    static let shareSetup = KeychainItem(service: "earshot.earmark", account: "share-setup")
}
