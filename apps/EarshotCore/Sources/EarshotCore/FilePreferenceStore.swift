import Foundation

/// A stored preference value. Only these two types are ever stored.
public enum PreferenceValue: Sendable, Equatable {
    case string(String)
    case data(Data)
}

public enum FilePreferenceStoreError: Error, Sendable, Equatable {
    case unavailable
}

/// Where the iPhone keeps its preferences.
public enum PhonePreferencesLocation {
    public static let folderName = "Settings"

    /// applicationSupport/Settings
    public static func folder(applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent(folderName, isDirectory: true)
    }

    /// applicationSupport/Settings/preferences.json
    public static func file(applicationSupport: URL) -> URL {
        folder(applicationSupport: applicationSupport)
            .appendingPathComponent(FilePreferenceStore.fileName, isDirectory: false)
    }
}

/// The iPhone's preferences: one JSON file, read once and cached, every
/// change written with AtomicFile. Thread-safe (one NSLock around the cache
/// and the write). The folder must exist and must already be protected; the
/// store never creates it.
public final class FilePreferenceStore: PreferenceStore, @unchecked Sendable {
    public static let fileName = "preferences.json"
    public let fileURL: URL

    private let logger: AppLogger
    private let lock = NSLock()
    /// nil until a load succeeds (or finds no file).
    private var cache: [String: PreferenceValue]?

    /// Removes leftover `.<fileName>.tmp-*` files in the folder (errors
    /// ignored). Does not read the file yet.
    public init(fileURL: URL, logger: AppLogger) {
        self.fileURL = fileURL
        self.logger = logger
        let prefix = ".\(fileURL.lastPathComponent).tmp-"
        let folder = fileURL.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: PreferenceStore

    public func string(forKey defaultName: String) -> String? {
        if case .string(let text)? = value(forKey: defaultName) { return text }
        return nil
    }

    public func data(forKey defaultName: String) -> Data? {
        if case .data(let bytes)? = value(forKey: defaultName) { return bytes }
        return nil
    }

    public func set(_ value: Any?, forKey defaultName: String) {
        guard let value else {
            removeObject(forKey: defaultName)
            return
        }
        if let text = value as? String {
            store(.string(text), forKey: defaultName)
        } else if let bytes = value as? Data {
            store(.data(bytes), forKey: defaultName)
        } else {
            logger.error("preference value of an unsupported type was not stored")
        }
    }

    public func removeObject(forKey defaultName: String) {
        lock.withLock {
            guard var values = loadedLocked(), values[defaultName] != nil else { return }
            values[defaultName] = nil
            saveLocked(values)
        }
    }

    // MARK: More

    public func value(forKey key: String) -> PreferenceValue? {
        lock.withLock { loadedLocked()?[key] }
    }

    /// False while the file exists but cannot be read; retried on each call.
    public var isAvailable: Bool {
        lock.withLock { loadedLocked() != nil }
    }

    /// Sorted keys; empty while unavailable.
    public var keys: [String] {
        lock.withLock { (loadedLocked() ?? [:]).keys.sorted() }
    }

    /// Adds every value whose key the store does not hold, in one write.
    /// Returns the keys added, in sorted order. No write when none is new.
    /// Throws FilePreferenceStoreError.unavailable, or the write's error
    /// (the cache is then unchanged).
    @discardableResult
    public func addMissing(_ values: [String: PreferenceValue]) throws -> [String] {
        try lock.withLock {
            guard var current = loadedLocked() else { throw FilePreferenceStoreError.unavailable }
            let added = values.keys.filter { current[$0] == nil }.sorted()
            if added.isEmpty { return [] }
            for key in added { current[key] = values[key] }
            do {
                try persistLocked(current)
            } catch {
                logger.error("preferences could not be saved")
                throw error
            }
            return added
        }
    }

    // MARK: Private

    private func store(_ value: PreferenceValue, forKey key: String) {
        lock.withLock {
            guard var values = loadedLocked(), values[key] != value else { return }
            values[key] = value
            saveLocked(values)
        }
    }

    private func saveLocked(_ values: [String: PreferenceValue]) {
        do {
            try persistLocked(values)
        } catch {
            logger.error("preferences could not be saved")
        }
    }

    /// Writes the file; only on success does the cache take `values`.
    private func persistLocked(_ values: [String: PreferenceValue]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(Document(schema: 1, values: values.mapValues(Entry.init)))
        try AtomicFile.write(bytes, to: fileURL)
        cache = values
    }

    /// The values, loading them when needed. nil while the file cannot be read.
    private func loadedLocked() -> [String: PreferenceValue]? {
        if let cache { return cache }
        let bytes: Data
        do {
            bytes = try Data(contentsOf: fileURL)
        } catch {
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                cache = [:]
                return cache
            }
            logger.error("preferences file could not be read")
            return nil
        }
        cache = Self.parse(bytes) ?? {
            logger.error("preferences file is not valid; starting empty")
            return [:]
        }()
        return cache
    }

    /// nil when the bytes are not a JSON object with an object `values`.
    /// Each entry is parsed on its own; a bad one is skipped.
    private static func parse(_ bytes: Data) -> [String: PreferenceValue]? {
        guard let object = try? JSONSerialization.jsonObject(with: bytes),
              let root = object as? [String: Any],
              let raw = root["values"] as? [String: Any] else { return nil }
        var values: [String: PreferenceValue] = [:]
        for (key, entry) in raw {
            guard let members = entry as? [String: Any], members.count == 1 else { continue }
            if let text = members["string"] as? String {
                values[key] = .string(text)
            } else if let encoded = members["data"] as? String, let bytes = Data(base64Encoded: encoded) {
                values[key] = .data(bytes)
            }
        }
        return values
    }

    private struct Document: Encodable {
        let schema: Int
        let values: [String: Entry]
    }

    /// One member, `string` or `data`. Hand-written: the synthesized form
    /// would encode `{"string":{"_0":...}}`.
    private struct Entry: Encodable {
        let value: PreferenceValue

        init(_ value: PreferenceValue) { self.value = value }

        private enum CodingKeys: String, CodingKey { case string, data }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch value {
            case .string(let text): try container.encode(text, forKey: .string)
            case .data(let bytes): try container.encode(bytes, forKey: .data)
            }
        }
    }
}
