#if os(iOS)
import Foundation

/// iPhone only. The Mac must never call these on the meetings folder: backup
/// exclusion would drop the archive from Time Machine.
///
/// The protection class is "until first user authentication", not "complete":
/// a background upload must read its body while the phone is locked.
enum DeviceFileProtection {
    static var protectionClass: FileProtectionType { .completeUntilFirstUserAuthentication }

    /// Excludes the folder from backup, sets its protection class, and sets the
    /// class on each regular file directly inside it (files made later take the
    /// folder's class).
    static func protectFolder(_ folder: URL) throws {
        try excludeFromBackup(folder)
        try setProtection(protectionClass, on: folder)
        let entries = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        for entry in entries {
            let isFile = try entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile ?? false
            if isFile { try setProtection(protectionClass, on: entry) }
        }
    }

    static func excludeFromBackup(_ url: URL) throws {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    static func setProtection(_ type: FileProtectionType, on url: URL) throws {
        try FileManager.default.setAttributes([.protectionKey: type], ofItemAtPath: url.path)
    }

    /// Reads through a fresh URL, so a cached value is not returned.
    static func isExcludedFromBackup(_ url: URL) throws -> Bool {
        let fresh = URL(fileURLWithPath: url.path)
        return try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false
    }

    static func protection(of url: URL) throws -> FileProtectionType? {
        let value = try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey]
        if let type = value as? FileProtectionType { return type }
        if let text = value as? String { return FileProtectionType(rawValue: text) }
        return nil
    }
}
#endif
