import Foundation

/// Reads a FLAC or WAV file's length from its header, without touching the
/// audio data. At most a few hundred bytes are read.
public enum AudioHeader {
    private static let maxWAVChunks = 64

    /// Length in seconds from the file's header, or nil when the file is not
    /// a FLAC or WAV this reader understands, or the header does not say.
    /// Never reads the audio data: at most 64 KB of the file in all.
    /// Symlinks are followed.
    public static func durationSeconds(of url: URL) -> Double? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let fileSize = Int64(clamping: size)
        guard let magic = read(handle, at: 0, count: 4), magic.count == 4 else { return nil }
        if magic == Array("fLaC".utf8) { return flac(handle, fileSize: fileSize) }
        if magic == Array("RIFF".utf8) { return wav(handle, fileSize: fileSize) }
        return nil
    }

    private static func read(_ handle: FileHandle, at offset: Int64, count: Int) -> [UInt8]? {
        guard offset >= 0, count >= 0 else { return nil }
        do {
            try handle.seek(toOffset: UInt64(offset))
            guard let data = try handle.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        } catch {
            return nil
        }
    }

    private static func le32(_ b: [UInt8], _ at: Int) -> UInt32 {
        UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
    }

    private static func flac(_ handle: FileHandle, fileSize: Int64) -> Double? {
        guard fileSize >= 42, let b = read(handle, at: 0, count: 42) else { return nil }
        guard b[4] & 0x7F == 0, b[5] == 0, b[6] == 0, b[7] == 34 else { return nil }
        let rate = UInt64(b[18]) << 12 | UInt64(b[19]) << 4 | UInt64(b[20] >> 4)
        let total = UInt64(b[21] & 0x0F) << 32 | UInt64(b[22]) << 24 | UInt64(b[23]) << 16
            | UInt64(b[24]) << 8 | UInt64(b[25])
        guard rate > 0, total > 0 else { return nil }
        return Double(total) / Double(rate)
    }

    private static func wav(_ handle: FileHandle, fileSize: Int64) -> Double? {
        guard fileSize >= 12, let head = read(handle, at: 0, count: 12),
              Array(head[8..<12]) == Array("WAVE".utf8) else { return nil }
        var offset: Int64 = 12
        var byteRate: UInt32?
        for _ in 0..<maxWAVChunks {
            guard offset + 8 <= fileSize, let h = read(handle, at: offset, count: 8) else { return nil }
            let id = Array(h[0..<4])
            let declared = Int64(le32(h, 4))
            let body = offset + 8
            if id == Array("fmt ".utf8) {
                guard declared >= 16, body + 16 <= fileSize, let f = read(handle, at: body, count: 16) else { return nil }
                let rate = le32(f, 8)
                guard rate > 0 else { return nil }
                byteRate = rate
            } else if id == Array("data".utf8) {
                guard let rate = byteRate else { return nil }
                let available = fileSize - body
                let size = (declared == 0 || declared == 0xFFFF_FFFF || declared > available) ? available : declared
                guard size > 0 else { return nil }
                return Double(size) / Double(rate)
            }
            if body + declared > fileSize { return nil }
            offset = body + declared + (declared % 2)
        }
        return nil
    }
}
