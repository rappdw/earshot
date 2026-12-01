import Foundation
#if os(macOS)
import Security
#endif

/// Whether this test host can use the data protection keychain.
enum KeychainHost {
    static let skipReason = "this Mac test host has no com.apple.application-identifier entitlement "
        + "(it is not signed with a provisioning profile), so the data protection keychain "
        + "answers errSecMissingEntitlement; run the tests team-signed"

    /// Always true on iOS, where a signed simulator or device app carries the
    /// app identifier. On macOS only when the host has the entitlement, which
    /// only a provisioning profile grants.
    static var canUseDataProtectionKeychain: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) != nil
        #else
        return true
        #endif
    }
}
