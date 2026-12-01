import Foundation
import Security
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

/// Tests never touch the app's token item: each uses its own service name and
/// deletes the item at the end, because on a device the test host is the real
/// app and may hold a real token.
@Suite(.serialized) struct KeychainItemTests {
    private func scratchItem() -> KeychainItem {
        KeychainItem(service: "earshot.tests.\(UUID().uuidString)", account: "token")
    }

    @Test func queriesAreDeviceOnly() {
        let item = KeychainItem(service: "earshot.tests.query", account: "token")
        let base = item.baseQuery()
        let add = item.addQuery(data: Data("value".utf8))
        let accessible = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String

        for query in [base, add] {
            #expect((query[kSecClass as String] as? String) == (kSecClassGenericPassword as String))
            #expect(query[kSecAttrService as String] as? String == "earshot.tests.query")
            #expect(query[kSecAttrAccount as String] as? String == "token")
            #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
            #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
            #expect(query[kSecAttrAccessGroup as String] == nil)
        }
        #expect(add[kSecAttrAccessible as String] as? String == accessible)
        #expect(add[kSecValueData as String] as? Data == Data("value".utf8))
        #expect(base[kSecValueData as String] == nil)
        #expect(base[kSecAttrAccessible as String] == nil)
        #expect(KeychainItem.token.service == "earshot.earmark")
        #expect(KeychainItem.token.account == "token")
    }

    @Test(.enabled(if: KeychainHost.canUseDataProtectionKeychain, Comment(rawValue: KeychainHost.skipReason)))
    func roundTripSaveReadReplaceDelete() throws {
        let item = scratchItem()
        defer { try? item.delete() }

        #expect(try item.read() == nil)
        try item.write(Data("first".utf8))
        #expect(try item.read() == Data("first".utf8))
        try item.write(Data("second".utf8))
        #expect(try item.read() == Data("second".utf8))

        var query = item.baseQuery()
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        #expect(status == errSecSuccess)
        #expect((result as? [[String: Any]])?.count == 1)

        try item.delete()
        #expect(try item.read() == nil)
        try item.delete()
    }

    @Test(.enabled(if: KeychainHost.canUseDataProtectionKeychain, Comment(rawValue: KeychainHost.skipReason)))
    func storedItemIsDeviceOnly() throws {
        let item = scratchItem()
        defer { try? item.delete() }
        try item.write(Data("value".utf8))

        let attributes = try #require(try item.storedAttributes())
        #expect(attributes[kSecAttrAccessible as String] as? String
                == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
        let synchronizable = attributes[kSecAttrSynchronizable as String]
        #expect(synchronizable == nil || (synchronizable as? Bool) == false)
        #expect(attributes[kSecAttrService as String] as? String == item.service)
        #expect(attributes[kSecAttrAccount as String] as? String == item.account)
    }
}
