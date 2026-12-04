import Foundation

/// Publishes a file without ever replacing one that is already there: the
/// bytes go to a temporary file, which is hard-linked to the target (link(2)
/// fails with EEXIST when the target exists) and then unlinked. A caller can
/// ask to keep that temporary's link (`holding`) until its write ends: while
/// the published file has two links, an atomic writer that follows a singly
/// linked file to its current path (Foundation on macOS) uses the path it was
/// given instead.
enum ExclusiveFile {
    /// Device and inode of a file, to tell later whether it is still the same file.
    struct Identity: Equatable {
        let device: UInt64
        let inode: UInt64
    }

    enum Result {
        /// The file is now at the target, as this call wrote it. `viaRename` is
        /// true when link(2) was not supported and rename(2) was used. `held` is
        /// the temporary file's own link to the published file, kept only when
        /// `holding` was true and link(2) published it (nil otherwise). The
        /// caller must end it with `release(_:)` or hand it to `removeIfUnchanged`.
        case published(Identity, viaRename: Bool, held: URL?)
        /// A regular file was already at the target; nothing was written.
        case exists
    }

    /// What link(2) can answer when the volume cannot make hard links.
    private static let linkUnsupported: [Int32] = [ENOTSUP, EOPNOTSUPP, EPERM, EXDEV, EMLINK, ENOSYS]

    /// Throws when the target cannot be written, or exists and is not a regular file.
    /// `linkFile` is link(2) unless a test replaces it (return -1 and set errno to fail).
    /// When link is unsupported the target is checked and the temporary file renamed
    /// onto it: a small window in which another writer could slip in, accepted for
    /// that case only.
    static func publish(_ data: Data, to url: URL, holding: Bool = false,
                        linkFile: (String, String) -> Int32 = { link($0, $1) }) throws -> Result {
        let temporary = AtomicFile.temporaryURL(for: url)
        var keep = false
        defer { if !keep { _ = unlink(temporary.path) } }
        try data.write(to: temporary, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: temporary)
        do {
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        let identity = identity(of: temporary)
        let unknown = Identity(device: 0, inode: 0)
        if linkFile(temporary.path, url.path) == 0 {
            keep = holding
            return .published(identity ?? unknown, viaRename: false, held: holding ? temporary : nil)
        }
        let code = errno
        if code == EEXIST, isRegularFile(url) { return .exists }
        if linkUnsupported.contains(code) {
            var present = stat()
            if lstat(url.path, &present) == 0 {
                if isRegularFile(url) { return .exists }
                throw CocoaError(.fileWriteFileExists)
            }
            if rename(temporary.path, url.path) == 0 {
                return .published(identity ?? unknown, viaRename: true, held: nil)
            }
        }
        var info: [String: Any] = [:]
        if let posix = POSIXErrorCode(rawValue: code) { info[NSUnderlyingErrorKey] = POSIXError(posix) }
        throw CocoaError(.fileWriteUnknown, userInfo: info)
    }

    /// Unlinks a held link; nil and an already-missing name are fine.
    static func release(_ held: URL?) {
        guard let held else { return }
        _ = unlink(held.path)
    }

    /// nil when there is no file (or it cannot be read).
    static func identity(of url: URL) -> Identity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return Identity(device: UInt64(truncatingIfNeeded: info.st_dev), inode: UInt64(truncatingIfNeeded: info.st_ino))
    }

    enum Discard: Equatable {
        /// The file was ours and is gone.
        case removed
        /// There was nothing at the name.
        case absent
        /// The file was not ours; it is back at its name.
        case restored
        /// The file was not ours and could not go back (something new is at the
        /// name). It stays under a hidden `.discard-` name, for the user.
        case keptHidden
    }

    /// Removes the file at `url` only when it is the file with `identity` that
    /// holds exactly `expected`. A writer that rewrites a file in place keeps its
    /// inode, so the bytes are compared too. The public name is never unlinked:
    /// the file is first renamed to a hidden name and checked there. If it is not
    /// ours it is linked back (link fails if something new appeared, and then it
    /// stays hidden). `held` is the temporary's link from `publish(holding:)`; it is
    /// always released here, and when the file is ours it goes before the hidden
    /// name, so a writer caught in between lands on the `.discard-` name that is
    /// never deleted. `afterRename` is for tests.
    static func removeIfUnchanged(_ url: URL, identity: Identity, expected: Data,
                                  held: URL? = nil,
                                  afterRename: () -> Void = {}) -> Discard {
        let hidden = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).discard-\(UUID().uuidString)")
        guard rename(url.path, hidden.path) == 0 else {
            release(held)
            return .absent
        }
        afterRename()
        if self.identity(of: hidden) == identity,
           let current = try? Data(contentsOf: hidden), current == expected {
            release(held)
            _ = unlink(hidden.path)
            return .removed
        }
        if link(hidden.path, url.path) == 0 {
            _ = unlink(hidden.path)
            release(held)
            return .restored
        }
        release(held)
        return .keptHidden
    }

    /// Removes leftover `.<name>.tmp-*` files of `names` in `folder` that were
    /// last modified before `cutoff`. Nothing else, `.discard-` files included.
    static func sweepTemporaries(in folder: URL, names: [String], olderThan cutoff: Date) {
        let fm = FileManager.default
        guard let listed = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for entry in listed where names.contains(where: { entry.hasPrefix(".\($0).tmp-") }) {
            let url = folder.appendingPathComponent(entry)
            guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  modified < cutoff, isRegularFile(url) else { continue }
            _ = unlink(url.path)
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG
    }
}
