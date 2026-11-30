import Foundation
import Testing
import EarshotCore

struct CRC32Tests {
    @Test func knownValues() {
        #expect(CRC32.checksum(Data()) == 0)
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        let pattern = Data((0..<(1 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ ($0 >> 8)) })
        #expect(CRC32.checksum(pattern) == RawZip.bitwiseCRC(pattern))
    }

    @Test(arguments: [0, 1, 7, 8, 9, 1000])
    func incrementalEqualsOneShot(split: Int) {
        let data = Data((0..<2500).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 5) })
        var crc = CRC32()
        crc.update(data.prefix(split))
        crc.update(data.dropFirst(split))
        #expect(crc.value == CRC32.checksum(data))
        #expect(crc.value == RawZip.bitwiseCRC(data))
    }
}
