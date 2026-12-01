import Foundation

public enum WAVRecordingError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Creating found a file already there.
    case alreadyExists
    /// repair: the file is not this module's layout.
    case notARecording
    /// An append would pass maxDataBytes.
    case full
    /// An append after close.
    case closed
    /// The operation's name only: "create", "write", "header", "sync", "close", "truncate".
    case io(String)

    public var description: String {
        switch self {
        case .alreadyExists: return "the recording file already exists"
        case .notARecording: return "the file is not a recording this app wrote"
        case .full: return "the recording file is full"
        case .closed: return "the recording file is closed"
        case .io(let operation): return "the recording file failed at \(operation)"
        }
    }
}

/// The layout of the capture file: a 44-byte header, then 16 kHz mono 16-bit
/// little-endian PCM.
public enum WAVRecording {
    public static let sampleRate = 16_000
    public static let channelCount = 1
    public static let bitsPerSample = 16
    public static let headerSize = 44
    /// Largest even data size whose RIFF size (data + 36) fits in UInt32.
    public static let maxDataBytes: Int64 = 4_294_967_258

    private static func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    private static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
    }

    /// The 44-byte header. Built by successive appends: one long `+` chain does
    /// not type-check in reasonable time.
    public static func header(dataBytes: UInt32) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(headerSize)
        bytes.append(contentsOf: Array("RIFF".utf8))
        bytes.append(contentsOf: le32(36 &+ dataBytes))
        bytes.append(contentsOf: Array("WAVE".utf8))
        bytes.append(contentsOf: Array("fmt ".utf8))
        bytes.append(contentsOf: le32(16))
        bytes.append(contentsOf: le16(1))
        bytes.append(contentsOf: le16(UInt16(channelCount)))
        bytes.append(contentsOf: le32(UInt32(sampleRate)))
        bytes.append(contentsOf: le32(UInt32(sampleRate * channelCount * bitsPerSample / 8)))
        bytes.append(contentsOf: le16(UInt16(channelCount * bitsPerSample / 8)))
        bytes.append(contentsOf: le16(UInt16(bitsPerSample)))
        bytes.append(contentsOf: Array("data".utf8))
        bytes.append(contentsOf: le32(dataBytes))
        return Data(bytes)
    }

    /// Makes a WAV this module wrote valid for its bytes on disk: drops a
    /// trailing odd byte, cuts data beyond maxDataBytes, writes both sizes,
    /// synchronizes. Returns the frame count. Throws .notARecording when the
    /// file is shorter than 44 bytes or its header differs from
    /// header(dataBytes:) outside bytes 4..<8 and 40..<44.
    public static func repair(_ url: URL) throws -> Int64 {
        let handle: FileHandle
        do { handle = try FileHandle(forUpdating: url) } catch { throw WAVRecordingError.io("create") }
        var closed = false
        defer { if !closed { try? handle.close() } }

        let size: UInt64
        do { size = try handle.seekToEnd() } catch { throw WAVRecordingError.io("write") }
        guard size >= UInt64(headerSize) else { throw WAVRecordingError.notARecording }
        let existing: Data
        do {
            try handle.seek(toOffset: 0)
            existing = try handle.read(upToCount: headerSize) ?? Data()
        } catch {
            throw WAVRecordingError.io("write")
        }
        guard existing.count == headerSize else { throw WAVRecordingError.notARecording }
        let expected = header(dataBytes: 0)
        for index in 0..<headerSize where !(4..<8).contains(index) && !(40..<44).contains(index) {
            if existing[existing.startIndex + index] != expected[expected.startIndex + index] {
                throw WAVRecordingError.notARecording
            }
        }

        var dataBytes = Int64(clamping: size) - Int64(headerSize)
        if dataBytes > maxDataBytes { dataBytes = maxDataBytes }
        dataBytes -= dataBytes % 2
        let wantedSize = UInt64(Int64(headerSize) + dataBytes)
        do {
            if size != wantedSize { try handle.truncate(atOffset: wantedSize) }
        } catch {
            throw WAVRecordingError.io("truncate")
        }
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: header(dataBytes: UInt32(dataBytes)))
        } catch {
            throw WAVRecordingError.io("header")
        }
        do { try handle.synchronize() } catch { throw WAVRecordingError.io("sync") }
        closed = true
        do { try handle.close() } catch { throw WAVRecordingError.io("close") }
        return dataBytes / 2
    }
}

/// Appends 16 kHz mono Int16 samples to a WAV whose header states the bytes
/// written after every append, so a kill leaves a file valid up to the last
/// completed write. Not thread-safe: MeetingRecorder uses it under its lock.
public final class WAVRecordingWriter {
    private let handle: FileHandle
    private let maxDataBytes: Int64
    private let syncEveryFrames: Int64
    private var framesSinceSync: Int64 = 0
    private var isClosed = false

    public private(set) var frameCount: Int64 = 0

    /// Creates the file with O_CREAT|O_EXCL (never overwrites) and writes header(dataBytes: 0).
    public init(creating url: URL, maxDataBytes: Int64 = WAVRecording.maxDataBytes,
                syncEveryFrames: Int64 = 160_000) throws {
        let descriptor = open(url.path, O_CREAT | O_EXCL | O_RDWR, 0o644)
        if descriptor < 0 {
            throw errno == EEXIST ? WAVRecordingError.alreadyExists : WAVRecordingError.io("create")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: WAVRecording.header(dataBytes: 0))
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw WAVRecordingError.io("write")
        }
        self.handle = handle
        self.maxDataBytes = min(maxDataBytes, WAVRecording.maxDataBytes)
        self.syncEveryFrames = max(1, syncEveryFrames)
    }

    /// Appends little-endian samples at the end, then rewrites the header's
    /// sizes to match, then synchronizes when syncEveryFrames frames passed
    /// since the last sync. Empty input does nothing. Throws .full (writing
    /// nothing) when the data would pass maxDataBytes.
    public func append(_ samples: [Int16]) throws {
        if isClosed { throw WAVRecordingError.closed }
        if samples.isEmpty { return }
        guard (frameCount + Int64(samples.count)) * 2 <= maxDataBytes else { throw WAVRecordingError.full }
        var bytes = [UInt8]()
        bytes.reserveCapacity(samples.count * 2)
        for sample in samples {
            let bits = UInt16(bitPattern: sample)
            bytes.append(UInt8(bits & 0xFF))
            bytes.append(UInt8(bits >> 8))
        }
        let end = UInt64(WAVRecording.headerSize) + UInt64(frameCount) * 2
        do {
            try handle.seek(toOffset: end)
            try handle.write(contentsOf: Data(bytes))
        } catch {
            throw WAVRecordingError.io("write")
        }
        let newCount = frameCount + Int64(samples.count)
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: WAVRecording.header(dataBytes: UInt32(newCount * 2)))
        } catch {
            // The samples are on disk; repair makes the header match.
            frameCount = newCount
            throw WAVRecordingError.io("header")
        }
        frameCount = newCount
        framesSinceSync += Int64(samples.count)
        if framesSinceSync >= syncEveryFrames {
            framesSinceSync = 0
            do { try handle.synchronize() } catch { throw WAVRecordingError.io("sync") }
        }
    }

    /// Final sizes, synchronize, close. Idempotent.
    public func close() throws {
        if isClosed { return }
        isClosed = true
        var failure: WAVRecordingError?
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: WAVRecording.header(dataBytes: UInt32(frameCount * 2)))
        } catch {
            failure = .io("header")
        }
        do { try handle.synchronize() } catch { failure = failure ?? .io("sync") }
        do { try handle.close() } catch { failure = failure ?? .io("close") }
        if let failure { throw failure }
    }

    deinit {
        if !isClosed { try? handle.close() }
    }
}
