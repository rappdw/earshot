import Foundation

public enum AtomicFile {
    /// Writes `data` to a new hidden file `.<name>.tmp-<UUID>` in the target's
    /// folder, synchronizes it, and renames it over `url`. On any failure the
    /// temporary file is removed and `url` is unchanged. The folder must exist.
    public static func write(_ data: Data, to url: URL) throws {
        let temporary = temporaryURL(for: url)
        var renamed = false
        defer {
            if !renamed { try? FileManager.default.removeItem(at: temporary) }
        }
        try data.write(to: temporary, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: temporary)
        do {
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        if rename(temporary.path, url.path) != 0 {
            let code = errno
            var info: [String: Any] = [:]
            if let posix = POSIXErrorCode(rawValue: code) {
                info[NSUnderlyingErrorKey] = POSIXError(posix)
            }
            throw CocoaError(.fileWriteUnknown, userInfo: info)
        }
        renamed = true
    }

    /// UTF-8 bytes of `text`.
    public static func write(_ text: String, to url: URL) throws {
        try write(Data(text.utf8), to: url)
    }

    /// A fresh `.<name>.tmp-<UUID>` next to `url`.
    public static func temporaryURL(for url: URL) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
    }
}
