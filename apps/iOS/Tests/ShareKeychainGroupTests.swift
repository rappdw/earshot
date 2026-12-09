import Foundation
import Security
import Testing
@testable import EarshotiOS

/// The token's Keychain item names no group, so it lives in the app ID group, which the share
/// extension also holds (DESIGN 4.5). The Team ID prefix is not asserted: the simulator's may be empty.
@Suite(.serialized) struct ShareKeychainGroupTests {
    @Test(.enabled(if: KeychainHost.canUseDataProtectionKeychain, Comment(rawValue: KeychainHost.skipReason)))
    func defaultGroupIsTheAppID() throws {
        let item = KeychainItem(service: "earshot.tests.\(UUID().uuidString)", account: "token")
        defer { try? item.delete() }
        try item.write(Data("value".utf8))
        let attributes = try #require(try item.storedAttributes())
        let group = try #require(attributes[kSecAttrAccessGroup as String] as? String)
        let appID = try #require(Bundle.main.bundleIdentifier)
        #expect(group.hasSuffix(appID), "the default group is the app ID")
        #expect(!group.hasPrefix("group."), "an App Group can never be the default")
    }

    @Test func shareSetupIsAnotherItemOfTheSameKind() {
        #expect(KeychainItem.shareSetup.service == KeychainItem.token.service)
        #expect(KeychainItem.shareSetup.account != KeychainItem.token.account)
        #expect(KeychainItem.shareSetup.baseQuery()[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(KeychainItem.shareSetup.addQuery(data: Data())[kSecAttrAccessible as String] as? String
                == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }
}
