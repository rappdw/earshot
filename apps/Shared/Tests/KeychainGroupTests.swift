#if os(macOS)
import Foundation
import Security
import Testing
@testable import EarshotMac

/// Runs only in a team-signed run: the app ID entitlement comes from a
/// provisioning profile, so CI's unsigned test host skips it.
@Suite(.serialized) struct KeychainGroupTests {
    @Test(.enabled(if: KeychainHost.canUseDataProtectionKeychain, Comment(rawValue: KeychainHost.skipReason)))
    func storedItemUsesTheAppIDGroup() throws {
        let task = try #require(SecTaskCreateFromSelf(nil))
        let appID = try #require(
            SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) as? String)
        let groups = try #require(
            SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String])
        #expect(groups == [appID])

        let bundleID = try #require(Bundle.main.bundleIdentifier)
        #expect(appID.hasSuffix(bundleID))
        let teamPrefix = String(appID.dropLast(bundleID.count))
        #expect(teamPrefix.count == 11)
        #expect(teamPrefix.hasSuffix("."))
        #expect(teamPrefix.dropLast().allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) })

        let item = KeychainItem(service: "earshot.tests.\(UUID().uuidString)", account: "token")
        defer { try? item.delete() }
        try item.write(Data("value".utf8))
        let attributes = try #require(try item.storedAttributes())
        #expect(attributes[kSecAttrAccessGroup as String] as? String == appID)
    }
}
#endif
