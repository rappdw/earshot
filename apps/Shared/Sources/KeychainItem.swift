import EarshotCore
import Foundation
import Security

/// A failed Keychain call. Holds the operation and the status only, never a
/// value.
struct KeychainError: Error, Equatable {
    enum Operation: Equatable { case read, write, delete, attributes }

    let operation: Operation
    let status: OSStatus
}

/// One generic password item in the data protection keychain, device-only and
/// not synchronizable. No access group is named, so the app ID is the group.
/// Every call blocks: call it off the main thread.
struct KeychainItem: Sendable {
    static let token = KeychainItem(service: "earshot.earmark", account: "token")

    let service: String
    let account: String

    /// Generic password class, service, account, synchronizable false, data
    /// protection keychain true. Used by every call.
    func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// baseQuery plus the accessibility class and the value.
    func addQuery(data: Data) -> [String: Any] {
        var query = baseQuery()
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecValueData as String] = data
        return query
    }

    /// nil when nothing is stored.
    func read() throws -> Data? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(operation: .read, status: status) }
        guard let data = result as? Data else { throw KeychainError(operation: .read, status: errSecDecode) }
        return data
    }

    /// Adds the item, or on a duplicate updates both the value and the
    /// accessibility class, so an item made with other attributes is brought
    /// in line.
    func write(_ data: Data) throws {
        let added = SecItemAdd(addQuery(data: data) as CFDictionary, nil)
        if added == errSecSuccess { return }
        guard added == errSecDuplicateItem else { throw KeychainError(operation: .write, status: added) }
        let changes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(baseQuery() as CFDictionary, changes as CFDictionary)
        guard updated == errSecSuccess else { throw KeychainError(operation: .write, status: updated) }
    }

    /// Nothing stored is success.
    func delete() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(operation: .delete, status: status)
        }
    }

    /// The item's attributes (not its value), or nil when nothing is stored.
    func storedAttributes() throws -> [String: Any]? {
        var query = baseQuery()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(operation: .attributes, status: status) }
        guard let attributes = result as? [String: Any] else {
            throw KeychainError(operation: .attributes, status: errSecDecode)
        }
        return attributes
    }
}

/// EarshotCore's `TokenStore` on the Keychain item.
struct KeychainTokenStore: TokenStore {
    let item: KeychainItem

    init(item: KeychainItem = .token) {
        self.item = item
    }

    func read() throws -> EarmarkToken? {
        do {
            guard let data = try item.read(), let text = String(data: data, encoding: .utf8) else { return nil }
            return EarmarkToken(text)
        } catch let error as KeychainError {
            throw TokenStoreError(operation: .read, status: error.status)
        }
    }

    func save(_ token: EarmarkToken) throws {
        do {
            try item.write(token.withSecret { Data($0.utf8) })
        } catch let error as KeychainError {
            throw TokenStoreError(operation: .save, status: error.status)
        }
    }

    func delete() throws {
        do {
            try item.delete()
        } catch let error as KeychainError {
            throw TokenStoreError(operation: .delete, status: error.status)
        }
    }
}
