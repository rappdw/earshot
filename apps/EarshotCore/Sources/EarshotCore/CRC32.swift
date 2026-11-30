import Foundation

/// CRC-32 as ZIP uses it (polynomial 0xEDB88320 reflected, init and final xor 0xFFFFFFFF).
public struct CRC32: Sendable, Equatable {
    private var state: UInt32 = 0xFFFF_FFFF

    public init() {}

    /// Eight 256-entry tables, flattened: table k starts at k * 256.
    private static let tables: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 8 * 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 }
            t[i] = c
        }
        for i in 0..<256 {
            var c = t[i]
            for k in 1..<8 {
                c = t[Int(c & 0xFF)] ^ (c >> 8)
                t[k * 256 + i] = c
            }
        }
        return t
    }()

    public mutating func update(_ bytes: UnsafeRawBufferPointer) {
        var crc = state
        let count = bytes.count
        var i = 0
        Self.tables.withUnsafeBufferPointer { t in
            while count - i >= 8 {
                let a = bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self).littleEndian ^ crc
                let b = bytes.loadUnaligned(fromByteOffset: i + 4, as: UInt32.self).littleEndian
                let t7: UInt32 = t[7 * 256 + Int(a & 0xFF)]
                let t6: UInt32 = t[6 * 256 + Int((a >> 8) & 0xFF)]
                let t5: UInt32 = t[5 * 256 + Int((a >> 16) & 0xFF)]
                let t4: UInt32 = t[4 * 256 + Int(a >> 24)]
                let t3: UInt32 = t[3 * 256 + Int(b & 0xFF)]
                let t2: UInt32 = t[2 * 256 + Int((b >> 8) & 0xFF)]
                let t1: UInt32 = t[1 * 256 + Int((b >> 16) & 0xFF)]
                let t0: UInt32 = t[Int(b >> 24)]
                let hi: UInt32 = t7 ^ t6
                let mid1: UInt32 = t5 ^ t4
                let mid2: UInt32 = t3 ^ t2
                let lo: UInt32 = t1 ^ t0
                let x: UInt32 = hi ^ mid1
                let y: UInt32 = mid2 ^ lo
                crc = x ^ y
                i += 8
            }
            while i < count {
                let index = Int((crc ^ UInt32(bytes[i])) & 0xFF)
                crc = t[index] ^ (crc >> 8)
                i += 1
            }
        }
        state = crc
    }

    public mutating func update(_ data: Data) {
        data.withUnsafeBytes { update($0) }
    }

    /// The checksum of everything given so far.
    public var value: UInt32 { state ^ 0xFFFF_FFFF }

    public static func checksum(_ data: Data) -> UInt32 {
        var crc = CRC32()
        crc.update(data)
        return crc.value
    }
}
