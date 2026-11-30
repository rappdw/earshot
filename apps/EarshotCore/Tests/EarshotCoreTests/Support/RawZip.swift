import Foundation

/// A ZIP builder independent of the production writer, with knobs for every malformed case.
struct RawZip {
    struct Entry {
        var name: String
        var nameBytes: [UInt8]? = nil
        var data: Data = Data()
        var method: UInt16 = 0
        var flags: UInt16 = 0x0800
        var crc: UInt32? = nil
        var declaredSize: UInt32? = nil
        var localName: String? = nil
        var madeBy: UInt16 = 0x0314
        var externalAttributes: UInt32 = 0x81A4_0000
        var centralOffset: UInt32? = nil
    }
    var entries: [Entry]
    var declaredEntryCount: UInt16? = nil
    var zip64Locator = false

    /// Bitwise CRC-32, independent of CRC32.swift.
    static func bitwiseCRC(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    private static func le32(_ v: UInt32) -> [UInt8] { le16(UInt16(v & 0xFFFF)) + le16(UInt16(v >> 16)) }

    func build() -> Data {
        var out: [UInt8] = []
        var central: [UInt8] = []
        for e in entries {
            let name = e.nameBytes ?? Array(e.name.utf8)
            let localName = e.localName.map { Array($0.utf8) } ?? name
            let crc = e.crc ?? Self.bitwiseCRC(e.data)
            let size = e.declaredSize ?? UInt32(e.data.count)
            let offset = UInt32(out.count)
            out += Self.le32(0x0403_4b50) + Self.le16(20) + Self.le16(e.flags) + Self.le16(e.method)
            out += Self.le16(0) + Self.le16(0x0021) + Self.le32(crc) + Self.le32(size) + Self.le32(size)
            out += Self.le16(UInt16(localName.count)) + Self.le16(0) + localName
            out += [UInt8](e.data)
            central += Self.le32(0x0201_4b50) + Self.le16(e.madeBy) + Self.le16(20) + Self.le16(e.flags)
            central += Self.le16(e.method) + Self.le16(0) + Self.le16(0x0021) + Self.le32(crc)
            central += Self.le32(size) + Self.le32(size) + Self.le16(UInt16(name.count))
            central += Self.le16(0) + Self.le16(0) + Self.le16(0) + Self.le16(0)
            central += Self.le32(e.externalAttributes) + Self.le32(e.centralOffset ?? offset) + name
        }
        let directoryOffset = UInt32(out.count)
        out += central
        if zip64Locator { out += Self.le32(0x0706_4b50) + [UInt8](repeating: 0, count: 16) }
        let count = declaredEntryCount ?? UInt16(entries.count)
        out += Self.le32(0x0605_4b50) + Self.le16(0) + Self.le16(0) + Self.le16(count) + Self.le16(count)
        out += Self.le32(UInt32(central.count)) + Self.le32(directoryOffset) + Self.le16(0)
        return Data(out)
    }

    /// "<folder>/<file>" entries.
    static func bundle(folder: String = BundleFixtures.folderName, files: [(String, Data)]) -> RawZip {
        RawZip(entries: files.map { Entry(name: "\(folder)/\($0.0)", data: $0.1) })
    }
}
