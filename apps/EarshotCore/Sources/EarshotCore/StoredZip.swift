import Foundation

// Stored-only ZIP, as DESIGN 4.4 and step 07 section 4.6 pin it. Internal:
// the public surface is MeetingBundle.

extension Array where Element == UInt8 {
    fileprivate mutating func appendLE16(_ v: UInt16) {
        append(UInt8(v & 0xFF)); append(UInt8(v >> 8))
    }
    fileprivate mutating func appendLE32(_ v: UInt32) {
        appendLE16(UInt16(v & 0xFFFF)); appendLE16(UInt16(v >> 16))
    }
}

enum ZipConstants {
    static let localSignature: UInt32 = 0x0403_4b50
    static let centralSignature: UInt32 = 0x0201_4b50
    static let endSignature: UInt32 = 0x0605_4b50
    static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    static let flagsUTF8: UInt16 = 0x0800
    static let dosDate: UInt16 = 0x0021
    static let madeBy: UInt16 = 0x0314
    static let externalAttributes: UInt32 = 0x81A4_0000
    static let localHeaderSize = 30
    static let centralHeaderSize = 46
    static let endRecordSize = 22
    static let maxDirectoryBytes: UInt64 = 65_536
}

struct StoredZipWriter {
    private struct Record {
        let name: [UInt8]
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private let handle: FileHandle
    private var position: UInt64 = 0
    private var records: [Record] = []

    init(handle: FileHandle) { self.handle = handle }

    /// Local header with CRC 0, the data in chunkSize reads, then the CRC patched in.
    mutating func addFile(name: String, file: MeetingBundleFile, source: any ByteSource) throws {
        let nameBytes = Array(name.utf8)
        let size = source.size
        let dataStart = position + UInt64(ZipConstants.localHeaderSize + nameBytes.count)
        guard dataStart + size <= UInt64(UInt32.max), size <= UInt64(UInt32.max) else {
            throw MeetingBundleError.totalTooLarge
        }
        let offset = UInt32(position)
        var header: [UInt8] = []
        header.appendLE32(ZipConstants.localSignature)
        header.appendLE16(20)
        header.appendLE16(ZipConstants.flagsUTF8)
        header.appendLE16(0)
        header.appendLE16(0)
        header.appendLE16(ZipConstants.dosDate)
        header.appendLE32(0)
        header.appendLE32(UInt32(size))
        header.appendLE32(UInt32(size))
        header.appendLE16(UInt16(nameBytes.count))
        header.appendLE16(0)
        header.append(contentsOf: nameBytes)
        try handle.write(contentsOf: Data(header))

        var crc = CRC32()
        var done: UInt64 = 0
        while done < size {
            let want = Int(min(UInt64(MeetingBundle.chunkSize), size - done))
            let chunk = try source.read(at: done, count: want)
            guard chunk.count == want else { throw MeetingBundleError.sourceChanged(file) }
            crc.update(chunk)
            try handle.write(contentsOf: chunk)
            done += UInt64(want)
        }
        let end = dataStart + size
        var patch: [UInt8] = []
        patch.appendLE32(crc.value)
        try handle.seek(toOffset: position + 14)
        try handle.write(contentsOf: Data(patch))
        try handle.seek(toOffset: end)
        position = end
        records.append(Record(name: nameBytes, crc: crc.value, size: UInt32(size), offset: offset))
    }

    mutating func finish() throws {
        var directory: [UInt8] = []
        for r in records {
            directory.appendLE32(ZipConstants.centralSignature)
            directory.appendLE16(ZipConstants.madeBy)
            directory.appendLE16(20)
            directory.appendLE16(ZipConstants.flagsUTF8)
            directory.appendLE16(0)
            directory.appendLE16(0)
            directory.appendLE16(ZipConstants.dosDate)
            directory.appendLE32(r.crc)
            directory.appendLE32(r.size)
            directory.appendLE32(r.size)
            directory.appendLE16(UInt16(r.name.count))
            directory.appendLE16(0)
            directory.appendLE16(0)
            directory.appendLE16(0)
            directory.appendLE16(0)
            directory.appendLE32(ZipConstants.externalAttributes)
            directory.appendLE32(r.offset)
            directory.append(contentsOf: r.name)
        }
        guard position + UInt64(directory.count) + UInt64(ZipConstants.endRecordSize) <= UInt64(UInt32.max),
              records.count < 0xFFFF else {
            throw MeetingBundleError.totalTooLarge
        }
        var end: [UInt8] = []
        end.appendLE32(ZipConstants.endSignature)
        end.appendLE16(0)
        end.appendLE16(0)
        end.appendLE16(UInt16(records.count))
        end.appendLE16(UInt16(records.count))
        end.appendLE32(UInt32(directory.count))
        end.appendLE32(UInt32(position))
        end.appendLE16(0)
        try handle.write(contentsOf: Data(directory + end))
    }
}

/// One checked file entry of an archive.
struct ZipFileEntry {
    let file: MeetingBundleFile
    let size: UInt64
    let crc: UInt32
    let dataOffset: UInt64
}

struct ParsedZip {
    let folder: String
    let entries: [ZipFileEntry]    // archive order, no directory entry
}

enum StoredZipReader {
    private static func early() -> MeetingBundleError { .notABundle(reason: "the file ended early") }

    static func readExact(_ source: any ByteSource, at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count >= 0 else { throw early() }
        if count == 0 { return [] }
        let data = try source.read(at: offset, count: count)
        guard data.count == count else { throw early() }
        return [UInt8](data)
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(u16(b, i)) | UInt32(u16(b, i + 2)) << 16 }

    private struct Central {
        let nameBytes: [UInt8]
        let madeBy: UInt16
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressedSize: UInt32
        let size: UInt32
        let external: UInt32
        let localOffset: UInt32
        var isDirectory = false
        var file: MeetingBundleFile?
    }

    /// Pass 1 up to and including the structure checks (steps 1 to 11).
    static func parse(_ source: any ByteSource, limits: MeetingBundleLimits) throws -> ParsedZip {
        let size = source.size
        let endSize = UInt64(ZipConstants.endRecordSize)
        // 1. End record.
        guard size >= endSize else { throw MeetingBundleError.notABundle(reason: "it is too small") }
        let tailStart = size - endSize >= 65_535 ? size - endSize - 65_535 : 0
        let tail = try readExact(source, at: tailStart, count: Int(size - tailStart))
        var endPos: Int?
        var p = tail.count - ZipConstants.endRecordSize
        while p >= 0 {
            if u32(tail, p) == ZipConstants.endSignature,
               p + ZipConstants.endRecordSize + Int(u16(tail, p + 20)) == tail.count {
                endPos = p
                break
            }
            p -= 1
        }
        guard let ep = endPos else { throw MeetingBundleError.notABundle(reason: "it is not a ZIP file") }
        let endOffset = tailStart + UInt64(ep)
        // 2. Unsupported variants.
        if ep >= 20, u32(tail, ep - 20) == ZipConstants.zip64LocatorSignature {
            throw MeetingBundleError.unsupported(reason: "ZIP64")
        }
        let disk = u16(tail, ep + 4), dirDisk = u16(tail, ep + 6)
        let onDisk = u16(tail, ep + 8), total = u16(tail, ep + 10)
        let dirSize = u32(tail, ep + 12), dirOffset = u32(tail, ep + 16)
        if disk != 0 || dirDisk != 0 { throw MeetingBundleError.unsupported(reason: "several disks") }
        if onDisk != total { throw MeetingBundleError.unsupported(reason: "several disks") }
        if total == 0xFFFF || dirSize == 0xFFFF_FFFF || dirOffset == 0xFFFF_FFFF {
            throw MeetingBundleError.unsupported(reason: "ZIP64")
        }
        // 3. Count.
        if Int(total) > limits.maxEntries { throw MeetingBundleError.tooManyEntries }
        // 4. Directory.
        guard UInt64(dirOffset) + UInt64(dirSize) == endOffset, UInt64(dirSize) <= ZipConstants.maxDirectoryBytes else {
            throw MeetingBundleError.notABundle(reason: "its directory is inconsistent")
        }
        let dir = try readExact(source, at: UInt64(dirOffset), count: Int(dirSize))
        // 5. Central headers.
        var central: [Central] = []
        var pos = 0
        for _ in 0..<Int(total) {
            guard pos + ZipConstants.centralHeaderSize <= dir.count, u32(dir, pos) == ZipConstants.centralSignature else {
                throw MeetingBundleError.notABundle(reason: "its directory is damaged")
            }
            let nameLen = Int(u16(dir, pos + 28)), extraLen = Int(u16(dir, pos + 30)), commentLen = Int(u16(dir, pos + 32))
            let next = pos + ZipConstants.centralHeaderSize + nameLen + extraLen + commentLen
            guard next <= dir.count else { throw MeetingBundleError.notABundle(reason: "its directory is damaged") }
            let nameStart = pos + ZipConstants.centralHeaderSize
            central.append(Central(nameBytes: Array(dir[nameStart..<(nameStart + nameLen)]),
                                   madeBy: u16(dir, pos + 4), flags: u16(dir, pos + 8), method: u16(dir, pos + 10),
                                   crc: u32(dir, pos + 16), compressedSize: u32(dir, pos + 20), size: u32(dir, pos + 24),
                                   external: u32(dir, pos + 38), localOffset: u32(dir, pos + 42)))
            pos = next
        }
        guard pos == dir.count else { throw MeetingBundleError.notABundle(reason: "its directory is damaged") }
        // 6. Names.
        var folder: String?
        for i in central.indices {
            let (dirName, fileName) = try splitName(central[i].nameBytes)
            if let folder {
                if dirName != folder { throw MeetingBundleError.unsafePath }
            } else {
                guard MeetingBundle.isValidFolderName(dirName) else { throw MeetingBundleError.invalidFolderName }
                folder = dirName
            }
            if fileName.isEmpty {
                central[i].isDirectory = true
            } else {
                guard let file = MeetingBundleFile(rawValue: fileName) else { throw MeetingBundleError.unknownFile }
                central[i].file = file
            }
        }
        // 7 and 8. Flags, method, attributes, directory entry.
        var directoryEntries = 0
        for c in central {
            if c.isDirectory {
                directoryEntries += 1
                if c.flags & 0x0041 != 0 || c.flags & ~ZipConstants.flagsUTF8 != 0 || c.method != 0 {
                    throw MeetingBundleError.unsupported(reason: "a directory entry with flags")
                }
            } else if let file = c.file {
                if c.flags & 0x0041 != 0 { throw MeetingBundleError.encrypted(file) }
                if c.flags & ~ZipConstants.flagsUTF8 != 0 { throw MeetingBundleError.unsupported(reason: "entry flags") }
                if c.method != 0 { throw MeetingBundleError.compressed(file) }
            }
            if c.compressedSize != c.size { throw MeetingBundleError.notABundle(reason: "its sizes are inconsistent") }
            if c.madeBy >> 8 == 3 {
                let type = (c.external >> 16) & 0o170000
                let allowed: UInt32 = c.isDirectory ? 0o040000 : 0o100000
                if type != 0 && type != allowed { throw MeetingBundleError.unsupported(reason: "a link or special file") }
            }
            if c.isDirectory && (c.size != 0 || c.crc != 0) {
                throw MeetingBundleError.notABundle(reason: "its directory entry is not empty")
            }
        }
        if directoryEntries > 1 { throw MeetingBundleError.notABundle(reason: "it has two directory entries") }
        // 9. Duplicates.
        var seen = Set<MeetingBundleFile>()
        for c in central {
            guard let file = c.file else { continue }
            if !seen.insert(file).inserted { throw MeetingBundleError.duplicateEntry(file) }
        }
        for channel in MeetingChannel.allCases {
            let both = MeetingBundleFile.allCases.filter { $0.channel == channel && seen.contains($0) }
            if both.count > 1 { throw MeetingBundleError.conflictingAudio(channel) }
        }
        // 10. Limits.
        var sum: UInt64 = 0
        for c in central {
            guard let file = c.file else { continue }
            if UInt64(c.size) > limits.limit(for: file) { throw MeetingBundleError.entryTooLarge(file) }
            sum += UInt64(c.size)
        }
        if sum > limits.totalBytes { throw MeetingBundleError.totalTooLarge }
        // 11. Local headers.
        var entries: [ZipFileEntry] = []
        var ranges: [(UInt64, UInt64)] = []
        for c in central {
            let start = UInt64(c.localOffset)
            guard start + UInt64(ZipConstants.localHeaderSize) <= UInt64(dirOffset) else {
                throw MeetingBundleError.notABundle(reason: "an entry lies outside the file")
            }
            let h = try readExact(source, at: start, count: ZipConstants.localHeaderSize)
            guard u32(h, 0) == ZipConstants.localSignature,
                  u16(h, 6) == c.flags, u16(h, 8) == c.method,
                  u32(h, 14) == c.crc, u32(h, 18) == c.compressedSize, u32(h, 22) == c.size,
                  Int(u16(h, 26)) == c.nameBytes.count else {
                throw MeetingBundleError.notABundle(reason: "an entry header does not match the directory")
            }
            let localName = try readExact(source, at: start + UInt64(ZipConstants.localHeaderSize), count: c.nameBytes.count)
            guard localName == c.nameBytes else {
                throw MeetingBundleError.notABundle(reason: "an entry header does not match the directory")
            }
            let dataOffset = start + UInt64(ZipConstants.localHeaderSize + c.nameBytes.count) + UInt64(u16(h, 28))
            let dataEnd = dataOffset + UInt64(c.size)
            guard dataEnd <= UInt64(dirOffset) else {
                throw MeetingBundleError.notABundle(reason: "an entry lies outside the file")
            }
            ranges.append((start, dataEnd))
            if let file = c.file {
                entries.append(ZipFileEntry(file: file, size: UInt64(c.size), crc: c.crc, dataOffset: dataOffset))
            }
        }
        ranges.sort { $0.0 < $1.0 }
        for i in ranges.indices.dropFirst() where ranges[i].0 < ranges[i - 1].1 {
            throw MeetingBundleError.notABundle(reason: "entries overlap")
        }
        guard let folder else { throw MeetingBundleError.missingRecord }
        return ParsedZip(folder: folder, entries: entries)
    }

    /// Applies the name rules of step 6; the second part is "" for the directory entry.
    private static func splitName(_ bytes: [UInt8]) throws -> (String, String) {
        guard !bytes.isEmpty, let name = String(data: Data(bytes), encoding: .utf8) else {
            throw MeetingBundleError.unsafePath
        }
        for scalar in name.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F || scalar == "\\" {
            throw MeetingBundleError.unsafePath
        }
        if name.hasPrefix("/") { throw MeetingBundleError.unsafePath }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, parts[0] != ".", parts[0] != "..",
              parts[1] != ".", parts[1] != ".." else {
            throw MeetingBundleError.unsafePath
        }
        return (parts[0], parts[1])
    }

    /// CRC-32 of an entry's data, read in chunkSize requests.
    static func crc(of entry: ZipFileEntry, in source: any ByteSource) throws -> UInt32 {
        var crc = CRC32()
        try stream(entry, in: source) { crc.update($0) }
        return crc.value
    }

    /// Calls `body` with each chunk of the entry's data.
    static func stream(_ entry: ZipFileEntry, in source: any ByteSource, _ body: (Data) throws -> Void) throws {
        var done: UInt64 = 0
        while done < entry.size {
            let want = Int(min(UInt64(MeetingBundle.chunkSize), entry.size - done))
            let chunk = try source.read(at: entry.dataOffset + done, count: want)
            guard chunk.count == want else { throw early() }
            try body(chunk)
            done += UInt64(want)
        }
    }
}
