import Foundation

/// The only file names a bundle may hold, in export order.
public enum MeetingBundleFile: String, Sendable, CaseIterable {
    case record = "meeting.json"
    case transcriptJSON = "transcript.json"
    case transcriptMarkdown = "transcript.md"
    case notes = "notes.md"
    case nearWAV = "near_me.wav", nearFLAC = "near_me.flac"
    case farWAV = "far_remote.wav", farFLAC = "far_remote.flac"

    /// nil for the four text files.
    public var channel: MeetingChannel? {
        switch self {
        case .nearWAV, .nearFLAC: return .near
        case .farWAV, .farFLAC: return .far
        default: return nil
        }
    }

    public var isAudio: Bool { channel != nil }
}

public struct MeetingBundleLimits: Sendable, Equatable {
    public var recordBytes: UInt64
    public var textBytes: UInt64
    public var audioBytes: UInt64
    public var totalBytes: UInt64
    public var maxEntries: Int

    public init(recordBytes: UInt64 = 1_048_576, textBytes: UInt64 = 67_108_864,
                audioBytes: UInt64 = 2_147_483_648, totalBytes: UInt64 = 4_000_000_000,
                maxEntries: Int = 16) {
        self.recordBytes = recordBytes
        self.textBytes = textBytes
        self.audioBytes = audioBytes
        self.totalBytes = totalBytes
        self.maxEntries = maxEntries
    }

    public static let standard = MeetingBundleLimits()

    public func limit(for file: MeetingBundleFile) -> UInt64 {
        switch file {
        case .record: return recordBytes
        case .transcriptJSON, .transcriptMarkdown, .notes: return textBytes
        default: return audioBytes
        }
    }
}

public struct MeetingBundleEntry: Sendable, Equatable {
    public let file: MeetingBundleFile
    public let size: UInt64
}

/// A bundle that passed every check.
public struct MeetingBundleContents: Sendable, Equatable {
    public let folderName: MeetingFolderName
    public let record: MeetingRecord
    public let entries: [MeetingBundleEntry]
    public var hasAudio: Bool { entries.contains { $0.file.isAudio } }
    public var totalBytes: UInt64 { entries.reduce(0) { $0 + $1.size } }
}

public enum MeetingBundleCollision: Sendable, Equatable {
    case refuse
    case keepBoth
}

public struct MeetingBundleImport: Sendable, Equatable {
    public let folder: MeetingFolder
    public let contents: MeetingBundleContents
    /// The bundle's folder name when the import was renamed, else nil.
    public let renamedFrom: String?
}

public enum MeetingBundleError: Error, Sendable, Equatable, CustomStringConvertible {
    case notABundle(reason: String)
    case unsupported(reason: String)
    case unsafePath
    case invalidFolderName
    case unknownFile
    case duplicateEntry(MeetingBundleFile)
    case conflictingAudio(MeetingChannel)
    case compressed(MeetingBundleFile)
    case encrypted(MeetingBundleFile)
    case crcMismatch(MeetingBundleFile)
    case entryTooLarge(MeetingBundleFile)
    case totalTooLarge
    case tooManyEntries
    case missingRecord
    case unreadableRecord(reason: String)
    case sourceChanged(MeetingBundleFile)
    case collision(existing: URL)
    case nameTaken(String)

    public var description: String {
        switch self {
        case .notABundle(let r): return "this file is not a \(AppName.display) meeting bundle (\(r))"
        case .unsupported(let r): return "this bundle uses a ZIP feature \(AppName.display) does not read (\(r))"
        case .unsafePath: return "this bundle has a file outside its meeting folder"
        case .invalidFolderName: return "this bundle's folder name is not a meeting name"
        case .unknownFile: return "this bundle holds a file \(AppName.display) does not import"
        case .duplicateEntry(let f): return "this bundle holds \(f.rawValue) twice"
        case .conflictingAudio(let c): return "this bundle holds two audio files for the \(c.rawValue) channel"
        case .compressed(let f): return "\(f.rawValue) in this bundle is compressed"
        case .encrypted(let f): return "\(f.rawValue) in this bundle is encrypted"
        case .crcMismatch(let f): return "\(f.rawValue) in this bundle is damaged"
        case .entryTooLarge(let f): return "\(f.rawValue) is larger than a bundle allows"
        case .totalTooLarge: return "this bundle is larger than \(AppName.display) allows"
        case .tooManyEntries: return "this bundle holds too many files"
        case .missingRecord: return "this bundle has no meeting.json"
        case .unreadableRecord(let r): return "this bundle's meeting.json cannot be read (\(r))"
        case .sourceChanged(let f): return "\(f.rawValue) changed while it was being exported"
        case .collision(let u): return "a meeting named \(u.lastPathComponent) is already in the library"
        case .nameTaken(let n): return "the folder name \(n) and its numbered forms are all taken"
        }
    }
}

public enum MeetingBundle {
    public static let fileExtension = "earshotmeeting"
    public static let chunkSize = 1 << 20
    public static let maxFolderNameBytes = 230
    /// Name prefix of the hidden folder an import copies into before it moves into place.
    public static let importStagingPrefix = ".import-"

    /// "<folder name>.earshotmeeting".
    public static func fileName(for folder: MeetingFolder) -> String {
        "\(folder.name).\(fileExtension)"
    }

    /// Parses as MeetingFolderName, slug only a-z 0-9 - _, at most maxFolderNameBytes UTF-8 bytes.
    public static func isValidFolderName(_ name: String) -> Bool {
        guard name.utf8.count <= maxFolderNameBytes, let parsed = MeetingFolderName(parsing: name) else { return false }
        for scalar in (parsed.slug ?? "").unicodeScalars {
            switch scalar.value {
            case 0x61...0x7A, 0x30...0x39, 0x2D, 0x5F: continue
            default: return false
            }
        }
        return true
    }

    // MARK: Export

    /// Writes the bundle to a temporary file beside `destination`, then
    /// renames it over `destination`. On any error the temporary file is
    /// removed and `destination` is unchanged.
    @discardableResult
    public static func export(_ folder: MeetingFolder, includeAudio: Bool, to destination: URL,
                              limits: MeetingBundleLimits = .standard,
                              openFile: (URL) throws -> any ByteSource = { try FileByteSource(url: $0) })
        throws -> MeetingBundleContents {
        let folderName = folder.name
        guard isValidFolderName(folderName), let parsedName = MeetingFolderName(parsing: folderName) else {
            throw MeetingBundleError.invalidFolderName
        }
        // Choose files, in MeetingBundleFile order.
        var chosen: [(MeetingBundleFile, URL)] = []
        for file in [MeetingBundleFile.record, .transcriptJSON, .transcriptMarkdown, .notes] {
            let url = folder.fileURL(file.rawValue)
            if isRegularFile(url) { chosen.append((file, url)) }
        }
        guard chosen.first?.0 == .record else { throw MeetingBundleError.missingRecord }
        if includeAudio {
            for channel in MeetingChannel.allCases {
                guard let url = MeetingAudio.find(channel, in: folder.url),
                      let file = MeetingBundleFile(rawValue: url.lastPathComponent) else { continue }
                chosen.append((file, url))
            }
        }
        // Open and check sizes.
        var sources: [(MeetingBundleFile, any ByteSource)] = []
        var total: UInt64 = 0
        for (file, url) in chosen {
            let source = try openFile(url)
            if source.size > limits.limit(for: file) { throw MeetingBundleError.entryTooLarge(file) }
            total += source.size
            if total > limits.totalBytes { throw MeetingBundleError.totalTooLarge }
            sources.append((file, source))
        }
        if sources.count > limits.maxEntries { throw MeetingBundleError.tooManyEntries }
        // The record must parse.
        let record = try readRecord(sources[0].1)

        let temporary = AtomicFile.temporaryURL(for: destination)
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var renamed = false
        defer { if !renamed { try? FileManager.default.removeItem(at: temporary) } }
        let handle = try FileHandle(forUpdating: temporary)
        do {
            var writer = StoredZipWriter(handle: handle)
            for (file, source) in sources {
                try writer.addFile(name: "\(folderName)/\(file.rawValue)", file: file, source: source)
            }
            try writer.finish()
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        if rename(temporary.path, destination.path) != 0 {
            let code = errno
            var info: [String: Any] = [:]
            if let posix = POSIXErrorCode(rawValue: code) { info[NSUnderlyingErrorKey] = POSIXError(posix) }
            throw CocoaError(.fileWriteUnknown, userInfo: info)
        }
        renamed = true
        return MeetingBundleContents(folderName: parsedName, record: record,
                                     entries: sources.map { MeetingBundleEntry(file: $0.0, size: $0.1.size) })
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Reads a source of at most recordBytes in chunks and parses it as meeting.json.
    private static func readRecord(_ source: any ByteSource) throws -> MeetingRecord {
        var data = Data()
        var done: UInt64 = 0
        while done < source.size {
            let want = Int(min(UInt64(chunkSize), source.size - done))
            let chunk = try source.read(at: done, count: want)
            guard chunk.count == want else { throw MeetingBundleError.sourceChanged(.record) }
            data.append(chunk)
            done += UInt64(want)
        }
        return try parseRecord(data)
    }

    private static func parseRecord(_ data: Data) throws -> MeetingRecord {
        do {
            return try MeetingRecord(data: data)
        } catch let e as JSONParseError {
            throw MeetingBundleError.unreadableRecord(reason: e.description)
        } catch let e as MeetingFolderError {
            if case .unreadable(_, let reason) = e { throw MeetingBundleError.unreadableRecord(reason: reason) }
            throw MeetingBundleError.unreadableRecord(reason: "it is not a JSON object")
        } catch {
            throw MeetingBundleError.unreadableRecord(reason: "it is not valid JSON")
        }
    }

    // MARK: Inspect

    private struct Checked {
        let contents: MeetingBundleContents
        let entries: [ZipFileEntry]
    }

    /// Pass 1: every check, writing nothing.
    private static func check(_ source: any ByteSource, limits: MeetingBundleLimits) throws -> Checked {
        let parsed = try StoredZipReader.parse(source, limits: limits)
        guard let recordEntry = parsed.entries.first(where: { $0.file == .record }) else {
            throw MeetingBundleError.missingRecord
        }
        var recordData = Data()
        var crc = CRC32()
        try StoredZipReader.stream(recordEntry, in: source) { chunk in
            crc.update(chunk)
            recordData.append(chunk)
        }
        guard crc.value == recordEntry.crc else { throw MeetingBundleError.crcMismatch(.record) }
        let record = try parseRecord(recordData)
        for entry in parsed.entries where entry.file != .record {
            guard try StoredZipReader.crc(of: entry, in: source) == entry.crc else {
                throw MeetingBundleError.crcMismatch(entry.file)
            }
        }
        guard let name = MeetingFolderName(parsing: parsed.folder) else { throw MeetingBundleError.invalidFolderName }
        let contents = MeetingBundleContents(folderName: name, record: record,
                                             entries: parsed.entries.map { MeetingBundleEntry(file: $0.file, size: $0.size) })
        return Checked(contents: contents, entries: parsed.entries)
    }

    /// Every import check, writing nothing.
    public static func inspect(_ source: any ByteSource,
                               limits: MeetingBundleLimits = .standard) throws -> MeetingBundleContents {
        try check(source, limits: limits).contents
    }

    public static func inspect(at url: URL,
                               limits: MeetingBundleLimits = .standard) throws -> MeetingBundleContents {
        try inspect(try FileByteSource(url: url), limits: limits)
    }

    // MARK: Import

    /// inspect, then the collision check, then the copy. `context` nil puts
    /// the meeting directly in the root.
    @discardableResult
    public static func importBundle(_ source: any ByteSource, into root: MeetingsRoot,
                                    context: MeetingContext?,
                                    onCollision: MeetingBundleCollision = .refuse,
                                    limits: MeetingBundleLimits = .standard) throws -> MeetingBundleImport {
        try importBundle(source, into: context.map { root.folder(for: $0) } ?? root.url, createParent: true,
                         collisionFolders: [root.url, root.folder(for: .business), root.folder(for: .personal)],
                         onCollision: onCollision, limits: limits)
    }

    /// The same into `parent` (a folder the user chose is never made:
    /// `createParent` false throws when it is not a directory). The collision
    /// check looks in every one of `collisionFolders`.
    @discardableResult
    public static func importBundle(_ source: any ByteSource, into parent: URL, createParent: Bool,
                                    collisionFolders locations: [URL],
                                    onCollision: MeetingBundleCollision = .refuse,
                                    limits: MeetingBundleLimits = .standard) throws -> MeetingBundleImport {
        let checked = try check(source, limits: limits)
        let baseName = checked.contents.folderName
        let bundleName = baseName.description
        let fm = FileManager.default

        func name(_ n: Int) -> String { n == 1 ? bundleName : baseName.withCollisionSuffix(n).description }
        func firstExisting(_ n: Int) -> URL? {
            for location in locations {
                let url = location.appendingPathComponent(name(n), isDirectory: true)
                if fm.fileExists(atPath: url.path) || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
                    return url
                }
            }
            return nil
        }
        /// The first free number from `n` (1 is the bundle's own name).
        func nextFree(from start: Int) throws -> Int {
            var n = start
            while n <= 99 {
                if firstExisting(n) == nil { return n }
                n += 1
            }
            throw MeetingBundleError.nameTaken(bundleName)
        }

        var n = 1
        if let existing = firstExisting(1) {
            if onCollision == .refuse { throw MeetingBundleError.collision(existing: existing) }
            n = try nextFree(from: 2)
        }

        if createParent {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        } else {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
        let staging = parent.appendingPathComponent("\(importStagingPrefix)\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var moved = false
        defer { if !moved { try? fm.removeItem(at: staging) } }

        for entry in checked.entries {
            let target = staging.appendingPathComponent(entry.file.rawValue)
            guard fm.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let handle = try FileHandle(forWritingTo: target)
            do {
                var crc = CRC32()
                try StoredZipReader.stream(entry, in: source) { chunk in
                    crc.update(chunk)
                    try handle.write(contentsOf: chunk)
                }
                try handle.synchronize()
                try handle.close()
                guard crc.value == entry.crc else { throw MeetingBundleError.crcMismatch(entry.file) }
            } catch {
                try? handle.close()
                throw error
            }
        }

        while true {
            let final = parent.appendingPathComponent(name(n), isDirectory: true)
            do {
                try fm.moveItem(at: staging, to: final)
                moved = true
                return MeetingBundleImport(folder: MeetingFolder(url: final), contents: checked.contents,
                                           renamedFrom: n == 1 ? nil : bundleName)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                if onCollision == .refuse { throw MeetingBundleError.collision(existing: final) }
                n = try nextFree(from: n + 1)
            }
        }
    }

    @discardableResult
    public static func importBundle(at url: URL, into root: MeetingsRoot, context: MeetingContext?,
                                    onCollision: MeetingBundleCollision = .refuse,
                                    limits: MeetingBundleLimits = .standard) throws -> MeetingBundleImport {
        try importBundle(try FileByteSource(url: url), into: root, context: context,
                         onCollision: onCollision, limits: limits)
    }
}
