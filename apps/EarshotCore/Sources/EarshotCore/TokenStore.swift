import Foundation

/// Where the earmark token lives. Calls block; make them off the main actor.
public protocol TokenStore: Sendable {
    /// nil when nothing is stored, or what is stored is not a valid token.
    func read() throws -> EarmarkToken?
    /// Adds the token, or replaces the stored one.
    func save(_ token: EarmarkToken) throws
    /// Removes the token. Nothing stored is not an error.
    func delete() throws
}

/// A token store call failed. Holds the operation and the OSStatus only, never
/// the token.
public struct TokenStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Operation: String, Sendable { case read, save, delete }

    public let operation: Operation
    /// The OSStatus.
    public let status: Int32

    public init(operation: Operation, status: Int32) {
        self.operation = operation
        self.status = status
    }

    public var message: String {
        switch operation {
        case .read: return "\(AppName.display) could not read the token from the Keychain (error \(status))."
        case .save: return "\(AppName.display) could not save the token in the Keychain (error \(status))."
        case .delete: return "\(AppName.display) could not remove the token from the Keychain (error \(status))."
        }
    }

    public var description: String { "TokenStoreError(\(operation.rawValue), \(status))" }
}

extension TokenStoreError {
    /// errSecMissingEntitlement
    public static let missingEntitlement: Int32 = -34018
    /// errSecInteractionNotAllowed
    public static let interactionNotAllowed: Int32 = -25308

    /// What the person can do about it, for the two statuses that have an
    /// answer. nil otherwise.
    public var hint: String? {
        switch status {
        case Self.missingEntitlement:
            return "This copy of \(AppName.display) is not allowed to use the Keychain. Install \(AppName.display) through TestFlight."
        case Self.interactionNotAllowed:
            return "Unlock this device, then try again."
        default:
            return nil
        }
    }

    /// `message`, then a space and the hint when there is one.
    var messageWithHint: String {
        guard let hint else { return message }
        return message + " " + hint
    }
}
