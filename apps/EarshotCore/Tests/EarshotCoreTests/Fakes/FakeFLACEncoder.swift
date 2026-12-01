import Foundation
import EarshotCore

/// A FLACEncoding that writes "fLaC" plus the WAV's data bytes, so a test can
/// tell what was encoded without a FLAC encoder.
final class FakeFLACEncoder: FLACEncoding, @unchecked Sendable {
    enum Mode: Sendable, Equatable {
        case matchWAV
        case fail
        case returnFrames(Int64)
    }

    private let lock = NSLock()
    private var mode: Mode
    private var recorded: [(source: URL, destination: URL)] = []

    init(mode: Mode = .matchWAV) { self.mode = mode }

    func set(mode: Mode) { lock.withLock { self.mode = mode } }
    var calls: [(source: URL, destination: URL)] { lock.withLock { recorded } }

    func encodeFLAC(from wav: URL, to destination: URL) throws -> Int64 {
        let current = lock.withLock { () -> Mode in
            recorded.append((wav, destination))
            return mode
        }
        if current == .fail { throw FakeInputError() }
        let bytes = try Data(contentsOf: wav)
        let data = bytes.dropFirst(WAVRecording.headerSize)
        var out = Data("fLaC".utf8)
        out.append(contentsOf: data)
        try out.write(to: destination, options: .withoutOverwriting)
        if case .returnFrames(let frames) = current { return frames }
        return Int64(data.count / 2)
    }
}
