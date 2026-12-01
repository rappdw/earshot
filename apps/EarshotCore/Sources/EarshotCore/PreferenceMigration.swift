import Foundation

public struct PreferenceMigrationReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, CaseIterable {
        /// Legacy held none of the keys as String or Data.
        case nothingToMove
        /// The file holds them (copied now or before); keys removed.
        case moved
        /// Nothing written, nothing removed.
        case storeUnavailable
        /// Nothing removed.
        case writeFailed
    }

    public let outcome: Outcome
    /// Keys written to the file in this run, in `keys` order.
    public let copied: [String]
    /// Keys legacy held as String or Data and that were then removed, in `keys` order.
    public let removed: [String]

    public init(outcome: Outcome, copied: [String], removed: [String]) {
        self.outcome = outcome
        self.copied = copied
        self.removed = removed
    }
}

public enum PreferenceMigration {
    /// Moves `keys` out of `legacy` into `store`. The file wins over legacy.
    /// Legacy keys are removed only after the file holds what was found, and
    /// only the keys read in this run, so a kill at any point is finished by
    /// the next run and an unreadable legacy store loses nothing.
    public static func run(from legacy: any PreferenceStore, into store: FilePreferenceStore,
                           keys: [String], logger: AppLogger) -> PreferenceMigrationReport {
        var found: [String: PreferenceValue] = [:]
        var foundKeys: [String] = []
        for key in keys where found[key] == nil {
            if let bytes = legacy.data(forKey: key) {
                found[key] = .data(bytes)
            } else if let text = legacy.string(forKey: key) {
                found[key] = .string(text)
            } else {
                continue
            }
            foundKeys.append(key)
        }

        guard store.isAvailable else {
            return PreferenceMigrationReport(outcome: .storeUnavailable, copied: [], removed: [])
        }

        if foundKeys.isEmpty {
            return PreferenceMigrationReport(outcome: .nothingToMove, copied: [], removed: [])
        }

        let added: [String]
        do {
            added = try store.addMissing(found)
        } catch {
            logger.error("preferences could not be moved out of defaults")
            return PreferenceMigrationReport(outcome: .writeFailed, copied: [], removed: [])
        }

        // Only keys read in this run. A legacy store that cannot be read yet
        // (a relaunch before first unlock) answers nil, and must lose nothing.
        for key in foundKeys { legacy.removeObject(forKey: key) }

        let addedSet = Set(added)
        let copied = foundKeys.filter { addedSet.contains($0) }
        logger.info("preferences moved out of defaults: \(copied.count) copied, \(foundKeys.count) removed")
        return PreferenceMigrationReport(outcome: .moved, copied: copied, removed: foundKeys)
    }
}
