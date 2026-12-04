import Foundation

/// Does what Foundation's `Data.write(.atomic)` does on macOS (swift-foundation
/// 6.0-6.3, FOUNDATION_FRAMEWORK): look the target up, then read its link count
/// and current path; with one link, rename onto that current path.
/// Each step is a call, so a test places it exactly.
final class PathFollowingAtomicWriter: @unchecked Sendable {
    private let target: URL
    private let lock = NSLock()
    private var descriptor: Int32 = -1
    private var resolved: String?

    init(target: URL) { self.target = target }

    /// getattrlist's lookup: opens the target read-only (holds the file) if it exists.
    func lookUp() {
        lock.lock(); defer { lock.unlock() }
        if descriptor >= 0 { close(descriptor) }
        descriptor = open(target.path, O_RDONLY)
    }

    /// getattrlist's attribute read: link count from fstat of the held fd; with
    /// one link, the current path is the folder entry with the same device and
    /// inode; otherwise (or nothing was looked up, or no entry matches) the target path.
    /// Closes the fd.
    func resolvePath() {
        lock.lock(); defer { lock.unlock() }
        var path = target.path
        if descriptor >= 0 {
            var info = stat()
            if fstat(descriptor, &info) == 0, info.st_nlink <= 1 {
                let folder = target.deletingLastPathComponent()
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                for name in names.sorted() {
                    var entry = stat()
                    let candidate = folder.appendingPathComponent(name).path
                    guard lstat(candidate, &entry) == 0 else { continue }
                    if UInt64(truncatingIfNeeded: entry.st_dev) == UInt64(truncatingIfNeeded: info.st_dev),
                       UInt64(truncatingIfNeeded: entry.st_ino) == UInt64(truncatingIfNeeded: info.st_ino) {
                        path = candidate
                        break
                    }
                }
            }
            close(descriptor)
            descriptor = -1
        }
        resolved = path
    }

    /// The path resolvePath chose (nil before it ran).
    var resolvedPath: String? {
        lock.lock(); defer { lock.unlock() }
        return resolved
    }

    /// Writes `.dat.nosync<pid>.<UUID>` in the target's folder and renames it
    /// onto the resolved path (the target path if resolvePath never ran).
    func finish(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        let destination = resolved ?? target.path
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".dat.nosync\(getpid()).\(UUID().uuidString)")
        guard (try? data.write(to: temporary)) != nil else { return }
        if rename(temporary.path, destination) != 0 { unlink(temporary.path) }
    }
}
