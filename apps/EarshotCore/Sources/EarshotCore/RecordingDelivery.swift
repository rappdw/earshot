import Foundation

/// Which folder of the meetings folder a Mac recording is delivered into.
public enum RecordingDestination: Sendable, Hashable, CaseIterable {
    case meetingsFolder
    case context(MeetingContext)

    /// Business, personal, then the meetings folder itself.
    public static var allCases: [RecordingDestination] {
        [.context(.business), .context(.personal), .meetingsFolder]
    }

    /// nil is the meetings folder itself.
    public init(_ context: MeetingContext?) {
        if let context { self = .context(context) } else { self = .meetingsFolder }
    }

    public var context: MeetingContext? {
        switch self {
        case .meetingsFolder: return nil
        case .context(let context): return context
        }
    }

    /// "Business", "Personal" or "Meetings folder".
    public var title: String {
        switch self {
        case .meetingsFolder: return "Meetings folder"
        case .context(let context): return context.title
        }
    }

    /// "business", "personal" or "root".
    public var stagingFolderName: String {
        switch self {
        case .meetingsFolder: return "root"
        case .context(let context): return context.rawValue
        }
    }

    public init?(stagingFolderName: String) {
        guard let found = Self.allCases.first(where: { $0.stagingFolderName == stagingFolderName }) else {
            return nil
        }
        self = found
    }
}

/// A Mac recording is made in the app container and moved into the meetings
/// folder when it is finished. This is the container side.
public struct MacRecordingStaging: Sendable, Hashable {
    public static let folderName = "Recordings"

    public let url: URL

    public init(url: URL) { self.url = url }

    /// applicationSupport/Recordings
    public init(applicationSupport: URL) {
        self.url = applicationSupport.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    public func parent(for destination: RecordingDestination) -> URL {
        url.appendingPathComponent(destination.stagingFolderName, isDirectory: true)
    }

    /// Non-hidden directories under the three destination folders, in allCases order then name.
    public func recordings() -> [StagedRecording] {
        var out: [StagedRecording] = []
        for destination in RecordingDestination.allCases {
            let parent = parent(for: destination)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []).sorted()
            for name in names where !name.hasPrefix(".") {
                let folderURL = parent.appendingPathComponent(name, isDirectory: true)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                out.append(StagedRecording(destination: destination, folder: MeetingFolder(url: folderURL)))
            }
        }
        return out
    }
}

public struct StagedRecording: Sendable, Equatable {
    public let destination: RecordingDestination
    public let folder: MeetingFolder

    public init(destination: RecordingDestination, folder: MeetingFolder) {
        self.destination = destination
        self.folder = folder
    }

    /// No marker: the recording is finished.
    public var isFinished: Bool { !RecordingFinisher.isUnfinished(folder) }
}

public enum DeliveryOutcome: Sendable, Equatable {
    case delivered(MeetingFolder)
    /// The root is missing or not a directory, or the parent cannot be made.
    case folderUnavailable
    /// The move failed for another reason; the recording stays staged.
    case failed
}

public struct DeliveryReport: Sendable, Equatable {
    public let delivered: [MeetingFolder]
    public let folderUnavailable: Bool
    public let failedCount: Int
    /// Finished recordings still in staging after the pass.
    public let waitingCount: Int
    /// Hidden incoming folders found with no staged source. They are kept, never deleted.
    public let orphanedCount: Int

    public init(delivered: [MeetingFolder], folderUnavailable: Bool, failedCount: Int, waitingCount: Int,
                orphanedCount: Int = 0) {
        self.delivered = delivered
        self.folderUnavailable = folderUnavailable
        self.failedCount = failedCount
        self.waitingCount = waitingCount
        self.orphanedCount = orphanedCount
    }
}

/// Moves finished staged recordings into the meetings folder. The source in
/// the app container is removed only after the meeting is complete in its final
/// place, so a kill at any point leaves the full audio somewhere. A recording
/// arrives under a hidden name and is then renamed, so the library never sees
/// half of one, and no existing meeting is replaced.
///
/// Order: copy to `.earshot-incoming-<name>`, check the copy (same files, same
/// sizes), write `.earshot-delivering` into the source (naming the exact final
/// folder), rename the copy with moveItem (which refuses an existing
/// destination; rename(2) would replace an empty directory), then remove the
/// source. The same order is used on one volume and across volumes.
///
/// A staged source is removed as delivered only when its marker names a final
/// folder that exists and holds every source file with identical bytes. A
/// folder is never taken for the placed one because it looks alike.
public enum RecordingDelivery {
    public static let incomingPrefix = ".earshot-incoming-"
    public static let deliveringMarkerName = ".earshot-delivering"
    /// The temporary files AtomicFile leaves while it writes the marker.
    public static let deliveringTemporaryPrefix = "..earshot-delivering.tmp-"

    private static func isDirectory(_ url: URL) -> Bool {
        var flag: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) && flag.boolValue
    }

    private static func fileType(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// A directory itself, not a symbolic link to one (attributesOfItem does not follow links).
    private static func isRealDirectory(_ url: URL) -> Bool { fileType(url) == .typeDirectory }

    /// A regular file itself, not a symbolic link to one.
    private static func isRegularFile(_ url: URL) -> Bool { fileType(url) == .typeRegular }

    /// The same file system object, by device and inode, or the same path once
    /// links are resolved.
    private static func sameObject(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path {
            return true
        }
        let first = try? FileManager.default.attributesOfItem(atPath: a.resolvingSymlinksInPath().path)
        let second = try? FileManager.default.attributesOfItem(atPath: b.resolvingSymlinksInPath().path)
        guard let first, let second,
              let fileA = first[.systemFileNumber] as? NSNumber, let fileB = second[.systemFileNumber] as? NSNumber,
              let sysA = first[.systemNumber] as? NSNumber, let sysB = second[.systemNumber] as? NSNumber else { return false }
        return fileA == fileB && sysA == sysB
    }

    private static func isMarkerFile(_ name: String) -> Bool {
        name == deliveringMarkerName || name.hasPrefix(deliveringTemporaryPrefix)
    }

    /// Removes the marker's temporary files from a source.
    private static func removeMarkerTemporaries(in source: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: source.path)) ?? [] where name.hasPrefix(deliveringTemporaryPrefix) {
            try? fm.removeItem(at: source.appendingPathComponent(name))
        }
    }

    /// Relative path to size, for every file under `folder`; nil when it cannot be read.
    private static func listing(of folder: URL, prefix: String = "") -> [String: Int64]? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return nil }
        var out: [String: Int64] = [:]
        for name in names where !(prefix.isEmpty && isMarkerFile(name)) {
            let url = folder.appendingPathComponent(name)
            if isRealDirectory(url) {
                guard let inner = listing(of: url, prefix: prefix + name + "/") else { return nil }
                out.merge(inner) { first, _ in first }
            } else {
                guard let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber else { return nil }
                out[prefix + name] = size.int64Value
            }
        }
        return out
    }

    /// Every file of `source` (the marker aside) is in `copy` with the same
    /// size and the same bytes.
    private static func contains(_ copy: URL, all source: URL) -> Bool {
        guard let wanted = listing(of: source), let have = listing(of: copy) else { return false }
        for (path, size) in wanted {
            guard have[path] == size,
                  isRegularFile(source.appendingPathComponent(path)), isRegularFile(copy.appendingPathComponent(path)),
                  sameBytes(source.appendingPathComponent(path), copy.appendingPathComponent(path)) else { return false }
        }
        return true
    }

    /// Compares two files in chunks.
    private static func sameBytes(_ a: URL, _ b: URL) -> Bool {
        guard let first = try? FileHandle(forReadingFrom: a), let second = try? FileHandle(forReadingFrom: b) else {
            return false
        }
        defer {
            try? first.close()
            try? second.close()
        }
        while true {
            do {
                // read(upToCount:) gives nil or empty data at the end of a file.
                let x = try first.read(upToCount: 1 << 20) ?? Data()
                let y = try second.read(upToCount: 1 << 20) ?? Data()
                if x != y { return false }
                if x.isEmpty { return true }
            } catch {
                return false
            }
        }
    }

    /// "<staging folder name of the destination>\n<final folder name>"
    private static func markerText(_ destination: RecordingDestination, _ finalName: String) -> Data {
        Data("\(destination.stagingFolderName)\n\(finalName)".utf8)
    }

    /// The final folder name the marker of `staged` names, or nil when there is
    /// no marker or it does not name a folder of this recording's destination.
    private static func markedName(_ staged: StagedRecording) -> String? {
        guard let data = FileManager.default.contents(atPath: staged.folder.fileURL(deliveringMarkerName).path),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0] == staged.destination.stagingFolderName else { return nil }
        let name = parts[1]
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return nil }
        return name
    }

    /// True when a staged recording of `destination` holds a `.earshot-delivering`
    /// marker naming `folderName` (markedName's rules): the meeting has been placed
    /// but its staged source is not yet removed. Every staged recording counts.
    public static func isDelivering(folderName: String, destination: RecordingDestination,
                                    staging: MacRecordingStaging) -> Bool {
        staging.recordings().contains { staged in
            staged.destination == destination && markedName(staged) == folderName
        }
    }

    /// Removes the files, then the marker, then the folder, so a kill in the
    /// middle leaves the marker with the rest of the files. `step` is a seam for
    /// tests: it is called with each item before it is removed, and returning
    /// false stops there, as a kill would.
    public static func removeStagedSource(_ source: URL, step: (URL) -> Bool = { _ in true }) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: source.path)) ?? []).sorted()
        for name in names where name != deliveringMarkerName {
            let url = source.appendingPathComponent(name)
            guard step(url) else { return }
            try? fm.removeItem(at: url)
        }
        let marker = source.appendingPathComponent(deliveringMarkerName)
        guard step(marker) else { return }
        try? fm.removeItem(at: marker)
        guard step(source) else { return }
        try? fm.removeItem(at: source)
    }

    /// The same file set and the same sizes.
    private static func identical(_ a: URL, _ b: URL) -> Bool {
        guard let first = listing(of: a), let second = listing(of: b) else { return false }
        return first == second
    }

    private static func candidateNames(_ name: String) -> [String] {
        let parsed = MeetingFolderName(parsing: name)
        return (1...99).map { n in
            if n == 1 { return name }
            if let parsed { return parsed.withCollisionSuffix(n).description }
            return "\(name)-\(n)"
        }
    }

    /// Chooses the first free name, writes the marker naming it into `source`,
    /// then renames `hidden` to it. Returns nil (marker removed) when no name works.
    private static func place(hidden: URL, name: String, in parent: URL, source: StagedRecording) -> URL? {
        let fm = FileManager.default
        let marker = source.folder.fileURL(deliveringMarkerName)
        for candidate in candidateNames(name) {
            let target = parent.appendingPathComponent(candidate, isDirectory: true)
            if fm.fileExists(atPath: target.path) { continue }
            do {
                try AtomicFile.write(markerText(source.destination, candidate), to: marker)
                try fm.moveItem(at: hidden, to: target)
                return target
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                break
            }
        }
        try? fm.removeItem(at: marker)
        return nil
    }

    /// `copy` is a seam for tests; the default is FileManager's copy.
    /// `afterRename` is a seam for tests, called with the source and the placed
    /// folder after the rename and before the source is removed.
    public static func deliver(_ staged: StagedRecording, to root: MeetingsRoot,
                               copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                               afterRename: (URL, URL) -> Void = { _, _ in })
        -> DeliveryOutcome {
        let fm = FileManager.default
        guard isDirectory(root.url) else { return .folderUnavailable }
        let parent = staged.destination.context.map { root.folder(for: $0) } ?? root.url
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            return .folderUnavailable
        }
        let name = staged.folder.name
        let source = staged.folder.url
        let hidden = parent.appendingPathComponent(incomingPrefix + name, isDirectory: true)
        // A marker from an earlier attempt that never reached its rename.
        try? fm.removeItem(at: staged.folder.fileURL(deliveringMarkerName))
        removeMarkerTemporaries(in: source)
        // The source is still here, so a hidden copy is an earlier, interrupted one.
        if fm.fileExists(atPath: hidden.path) {
            do { try fm.removeItem(at: hidden) } catch { return .failed }
        }
        do {
            try copy(source, hidden)
        } catch {
            try? fm.removeItem(at: hidden)
            return .failed
        }
        guard identical(source, hidden) else {
            try? fm.removeItem(at: hidden)
            return .failed
        }
        guard let placed = place(hidden: hidden, name: name, in: parent, source: staged) else {
            try? fm.removeItem(at: hidden)
            return .failed
        }
        // The meeting is complete in its final place: only now is the source removed.
        // A failure here is repaired by the next cleanUpIncoming.
        afterRename(source, placed)
        removeStagedSource(source)
        return .delivered(MeetingFolder(url: placed))
    }

    /// cleanUpIncoming, then deliver every finished staged recording in order.
    /// After the first folderUnavailable nothing more is tried. A nil root (no
    /// usable meetings folder) delivers nothing and reports folderUnavailable
    /// when a finished recording is waiting.
    public static func deliverAll(from staging: MacRecordingStaging, to root: MeetingsRoot?,
                                  copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) })
        -> DeliveryReport {
        guard let root else {
            let waiting = staging.recordings().filter(\.isFinished).count
            return DeliveryReport(delivered: [], folderUnavailable: waiting > 0, failedCount: 0,
                                  waitingCount: waiting)
        }
        let orphans = cleanUpIncoming(in: root, staging: staging)
        var delivered: [MeetingFolder] = []
        var unavailable = false
        var failed = 0
        for staged in staging.recordings() where staged.isFinished {
            switch deliver(staged, to: root, copy: copy) {
            case .delivered(let folder): delivered.append(folder)
            case .folderUnavailable: unavailable = true
            case .failed: failed += 1
            }
            if unavailable { break }
        }
        let waiting = staging.recordings().filter(\.isFinished).count
        return DeliveryReport(delivered: delivered, folderUnavailable: unavailable, failedCount: failed,
                              waitingCount: waiting, orphanedCount: orphans)
    }

    /// Repairs what a kill left behind. Returns the number of hidden folders
    /// that have no staged source, which are kept.
    ///
    /// - A hidden `.earshot-incoming-*` folder whose staged source exists is an
    ///   interrupted copy: it is removed (the source is intact, because it is
    ///   removed only after the rename) and delivery runs again.
    /// - One with no source cannot happen in this order. It is kept and counted.
    /// - A staged source with a marker naming a final folder that exists and
    ///   holds every file with identical bytes was killed between the rename and
    ///   its removal: the source is removed. With no marker, or a marker naming
    ///   a folder that is missing or different, the source is kept (and the
    ///   marker removed).
    @discardableResult
    public static func cleanUpIncoming(in root: MeetingsRoot, staging: MacRecordingStaging) -> Int {
        let fm = FileManager.default
        let places: [(parent: URL, destination: RecordingDestination)] = [
            (root.url, .meetingsFolder),
            (root.folder(for: .business), .context(.business)),
            (root.folder(for: .personal), .context(.personal)),
        ]
        var orphans = 0
        for place in places {
            let names = ((try? fm.contentsOfDirectory(atPath: place.parent.path)) ?? []).sorted()
            for entry in names where entry.hasPrefix(incomingPrefix) {
                let hidden = place.parent.appendingPathComponent(entry, isDirectory: true)
                guard isDirectory(hidden) else { continue }
                let name = String(entry.dropFirst(incomingPrefix.count))
                guard !name.isEmpty else { continue }
                let source = staging.parent(for: place.destination).appendingPathComponent(name, isDirectory: true)
                if fm.fileExists(atPath: source.path) {
                    try? fm.removeItem(at: hidden)
                } else {
                    orphans += 1
                }
            }
        }
        for staged in staging.recordings() where staged.isFinished {
            let parent = staged.destination.context.map { root.folder(for: $0) } ?? root.url
            let marker = staged.folder.fileURL(deliveringMarkerName)
            // A kill during the marker write leaves a temporary file.
            removeMarkerTemporaries(in: staged.folder.url)
            let contents = (try? fm.contentsOfDirectory(atPath: staged.folder.url.path)) ?? []
            // Everything was removed but the folder: nothing to deliver.
            if contents.allSatisfy({ $0 == deliveringMarkerName }) {
                removeStagedSource(staged.folder.url)
                continue
            }
            guard let finalName = markedName(staged) else {
                // No marker, or one that names nothing: never delivered, whatever else exists.
                try? fm.removeItem(at: marker)
                continue
            }
            let final = parent.appendingPathComponent(finalName, isDirectory: true)
            // The named folder must be a real directory, not a link, and not the source itself.
            if isRealDirectory(final), !sameObject(final, staged.folder.url), contains(final, all: staged.folder.url) {
                removeStagedSource(staged.folder.url)
            } else {
                // The kill came before the rename, or the folder is not ours: deliver again.
                try? fm.removeItem(at: marker)
            }
        }
        return orphans
    }
}
