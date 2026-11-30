import Foundation
import EarshotCore

enum BundleAssertions {
    /// The bundle error a body throws; nil when it throws nothing or another error.
    static func bundleError(_ body: () throws -> Void) -> MeetingBundleError? {
        do { try body() } catch let e as MeetingBundleError { return e } catch { return nil }
        return nil
    }

    /// Exports the world's source folder to w.export and returns its bytes.
    static func exportedBytes(_ w: BundleFixtures.World, includeAudio: Bool = true,
                              source: MeetingFolder? = nil) throws -> Data {
        try MeetingBundle.export(source ?? w.source, includeAudio: includeAudio, to: w.export)
        return try Data(contentsOf: w.export)
    }

    /// Names of the files (not directories) directly in `dir`, sorted.
    static func fileNames(_ dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    }

    /// Entry names, methods, flags and sizes read straight from a bundle's central directory.
    static func centralDirectory(_ data: Data) -> [(name: String, method: UInt16, flags: UInt16, compressed: UInt32, size: UInt32)] {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        let end = b.count - 22
        var pos = u32(end + 16)
        var out: [(String, UInt16, UInt16, UInt32, UInt32)] = []
        for _ in 0..<u16(end + 10) {
            let nameLen = u16(pos + 28)
            let name = String(decoding: b[(pos + 46)..<(pos + 46 + nameLen)], as: UTF8.self)
            out.append((name, UInt16(u16(pos + 10)), UInt16(u16(pos + 8)), UInt32(u32(pos + 20)), UInt32(u32(pos + 24))))
            pos += 46 + nameLen + u16(pos + 30) + u16(pos + 32)
        }
        return out
    }
}
