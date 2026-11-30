import Foundation
import EarshotCore

/// Wraps a ByteSource and records the requests made of it.
final class RecordingByteSource: ByteSource {
    private let inner: any ByteSource
    private(set) var requestCount = 0
    private(set) var largestRequest = 0
    private(set) var bytesRead = 0

    init(wrapping inner: any ByteSource) { self.inner = inner }

    var size: UInt64 { inner.size }

    func read(at offset: UInt64, count: Int) throws -> Data {
        requestCount += 1
        largestRequest = max(largestRequest, count)
        let data = try inner.read(at: offset, count: count)
        bytesRead += data.count
        return data
    }
}
