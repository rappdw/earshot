import Foundation
import EarshotCore

/// Serves one Data for its first `switchAfterReads` reads and another after.
final class SwitchingByteSource: ByteSource {
    private let first: Data, then: Data
    private let switchAfterReads: Int
    private var reads = 0

    init(first: Data, then: Data, switchAfterReads: Int) {
        self.first = first
        self.then = then
        self.switchAfterReads = switchAfterReads
    }

    var size: UInt64 { UInt64(first.count) }

    func read(at offset: UInt64, count: Int) throws -> Data {
        let data = reads < switchAfterReads ? first : then
        reads += 1
        guard offset < UInt64(data.count) else { return Data() }
        let start = Int(offset)
        return Data(data[start..<min(data.count, start + count)])
    }
}

/// A ByteSource over Data.
final class DataByteSource: ByteSource {
    private let data: Data
    init(_ data: Data) { self.data = data }
    var size: UInt64 { UInt64(data.count) }
    func read(at offset: UInt64, count: Int) throws -> Data {
        guard offset < UInt64(data.count) else { return Data() }
        let start = Int(offset)
        return Data(data[start..<min(data.count, start + count)])
    }
}
