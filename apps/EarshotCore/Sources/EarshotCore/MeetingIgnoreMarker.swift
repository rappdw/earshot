import Foundation

extension MeetingFolder {
    private var ignoreMarkerURL: URL { fileURL(Self.ignoreMarkerFileName) }

    private var ignoreMarkerIsFile: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: ignoreMarkerURL.path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    /// .earshot-ignore is a file (symlinks followed). A folder of that name does not count.
    public var isIgnored: Bool { ignoreMarkerIsFile }

    /// Writes an empty .earshot-ignore (atomic). Idempotent. Throws when the
    /// folder does not exist or cannot be written.
    public func markIgnored() throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile)
        }
        try AtomicFile.write(Data(), to: ignoreMarkerURL)
    }

    /// Removes .earshot-ignore when it is a file. No-op when absent or when
    /// the name is a folder. Throws only when removal fails.
    public func clearIgnored() throws {
        guard ignoreMarkerIsFile else { return }
        try FileManager.default.removeItem(at: ignoreMarkerURL)
    }
}
