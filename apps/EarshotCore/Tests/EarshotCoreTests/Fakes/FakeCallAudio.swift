import Foundation
import EarshotCore

/// A CallAudioReading over bytes or given samples. Records what it opens. Its
/// gate makes the opens that follow wait, so a test can hold the labelling.
final class FakeCallAudio: CallAudioReading, @unchecked Sendable {
    enum Mode: Sendable {
        /// A file's bytes read as little-endian Int16, then /32768; an odd last byte is dropped.
        case bytesAsPCM16
        /// Samples keyed by lastPathComponent; other names fall back to bytes.
        case samples([String: [Float]])
        /// Throws .unreadable for these names: at open when `onPass` is nil, else at the
        /// first next() of that open of the name (1 is the first open).
        case fail(names: Set<String>, onPass: Int?)
    }

    private let lock = NSLock()
    private var current: Mode
    private var size: Int
    private var log: [String] = []
    private var opensOfName: [String: Int] = [:]
    private var gateClosed = false
    private let gate = DispatchSemaphore(value: 0)
    private let blockedContinuation: AsyncStream<Void>.Continuation
    /// Yields once each time an open waits at the closed gate.
    let blocked: AsyncStream<Void>

    init(_ mode: Mode = .bytesAsPCM16, chunkSize: Int = 4096) {
        current = mode
        size = chunkSize
        (blocked, blockedContinuation) = AsyncStream.makeStream(of: Void.self)
    }

    var mode: Mode {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    var chunkSize: Int {
        get { lock.withLock { size } }
        set { lock.withLock { size = newValue } }
    }

    /// The last path components opened, in order.
    var opened: [String] { lock.withLock { log } }
    var openCount: Int { opened.count }

    func closeGate() { lock.withLock { gateClosed = true } }

    func openGate() {
        lock.withLock { gateClosed = false }
        for _ in 0..<4 { gate.signal() }
    }

    func open(_ url: URL) throws -> any CallAudioStream {
        let name = url.lastPathComponent
        let (used, chunk, mustWait, pass): (Mode, Int, Bool, Int) = lock.withLock {
            log.append(name)
            opensOfName[name, default: 0] += 1
            return (current, size, gateClosed, opensOfName[name] ?? 1)
        }
        if mustWait {
            blockedContinuation.yield()
            gate.wait()
        }
        var failAtNext = false
        if case .fail(let names, let onPass) = used, names.contains(name) {
            guard let onPass else { throw CallAudioError.unreadable }
            failAtNext = pass == onPass
        }
        var samples: [Float]
        if case .samples(let table) = used, let given = table[name] {
            samples = given
        } else {
            guard let data = try? Data(contentsOf: url) else { throw CallAudioError.unreadable }
            samples = Self.pcm16(data)
        }
        return FakeCallStream(samples: samples, chunk: max(1, chunk), failsAtNext: failAtNext)
    }

    static func pcm16(_ data: Data) -> [Float] {
        let bytes = [UInt8](data)
        var out: [Float] = []
        out.reserveCapacity(bytes.count / 2)
        var i = 0
        while i + 1 < bytes.count {
            let value = Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8)
            out.append(Float(value) / 32768)
            i += 2
        }
        return out
    }
}

final class FakeCallStream: CallAudioStream {
    private let samples: [Float]
    private let chunk: Int
    private let failsAtNext: Bool
    private var position = 0

    init(samples: [Float], chunk: Int, failsAtNext: Bool) {
        self.samples = samples
        self.chunk = chunk
        self.failsAtNext = failsAtNext
    }

    func next() throws -> [Float]? {
        if failsAtNext { throw CallAudioError.unreadable }
        guard position < samples.count else { return nil }
        let end = min(samples.count, position + chunk)
        defer { position = end }
        return Array(samples[position..<end])
    }
}
