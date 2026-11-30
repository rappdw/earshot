import Foundation

/// Random-access reads. Not Sendable: used inside one synchronous call.
public protocol ByteSource: AnyObject {
    var size: UInt64 { get }
    /// Bytes [offset, offset + count) clipped to `size`; fewer only at the end.
    /// Callers never ask for more than MeetingBundle.chunkSize.
    func read(at offset: UInt64, count: Int) throws -> Data
}

public final class FileByteSource: ByteSource {
    private let handle: FileHandle
    public let size: UInt64

    /// Opens `url` for reading; `size` is taken once, here. Throws for a
    /// missing file or a directory.
    public init(url: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let handle = try FileHandle(forReadingFrom: url)
        do {
            size = try handle.seekToEnd()
        } catch {
            try? handle.close()
            throw error
        }
        self.handle = handle
    }

    public func read(at offset: UInt64, count: Int) throws -> Data {
        guard count > 0, offset < size else { return Data() }
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }

    deinit { try? handle.close() }
}
