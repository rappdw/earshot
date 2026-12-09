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
    /// The destination's current folder is one the user chose and it cannot be
    /// reached. The recording stays staged and the pass goes on.
    case contextFolderUnavailable(MeetingContext)
}

public struct DeliveryReport: Sendable, Equatable {
    public let delivered: [MeetingFolder]
    public let folderUnavailable: Bool
    public let failedCount: Int
    /// Finished recordings still in staging after the pass.
    public let waitingCount: Int
    /// Hidden incoming folders found with no staged source. They are kept, never deleted.
    public let orphanedCount: Int
    /// Contexts whose chosen current folder could not be reached, so a finished
    /// recording of theirs was left staged. Each once, in the order met.
    public let unavailableContexts: [MeetingContext]

    public init(delivered: [MeetingFolder], folderUnavailable: Bool, failedCount: Int, waitingCount: Int,
                orphanedCount: Int = 0, unavailableContexts: [MeetingContext] = []) {
        self.delivered = delivered
        self.folderUnavailable = folderUnavailable
        self.failedCount = failedCount
        self.waitingCount = waitingCount
        self.orphanedCount = orphanedCount
        self.unavailableContexts = unavailableContexts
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

    /// "<staging folder name of the destination>\n<final folder name>", and for
    /// a folder the user chose a third line, its location key
    /// ("business@<id>"). The standard folders keep the two-line form.
    private static func markerText(_ destination: RecordingDestination, _ finalName: String,
                                   chosenLocationKey: String?) -> Data {
        var text = "\(destination.stagingFolderName)\n\(finalName)"
        if let chosenLocationKey { text += "\n" + chosenLocationKey }
        return Data(text.utf8)
    }

    /// What a staged recording's marker names.
    private struct Marker {
        let name: String
        /// The third line: a chosen location key; nil for a two-line marker.
        let chosenLocationKey: String?
    }

    /// The marker of `staged`, or nil when there is none or it does not name a
    /// folder of this recording's destination: 2 or 3 lines, line 1 the
    /// destination's staging name, a valid final name, and with 3 lines a
    /// chosen location key of the destination's context.
    private static func marker(of staged: StagedRecording) -> Marker? {
        guard let data = FileManager.default.contents(atPath: staged.folder.fileURL(deliveringMarkerName).path),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 || parts.count == 3, parts[0] == staged.destination.stagingFolderName else { return nil }
        let name = parts[1]
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return nil }
        guard parts.count == 3 else { return Marker(name: name, chosenLocationKey: nil) }
        let key = parts[2]
        guard key.contains("@"), let parsed = MacMeetingsLocation.parseKey(key + "/x"),
              parsed.context != nil, parsed.context == staged.destination.context else { return nil }
        return Marker(name: name, chosenLocationKey: key)
    }

    /// The location key a marker names: its third line, else the destination's
    /// standard one (nil for the meetings folder itself).
    private static func locationKey(of marker: Marker, _ staged: StagedRecording) -> String? {
        marker.chosenLocationKey ?? staged.destination.context?.rawValue
    }

    /// True when a staged recording holds a `.earshot-delivering` marker
    /// naming `folderName` in the location `locationKey` (nil is the meetings
    /// folder, "business" the standard business folder, "business@<id>" a
    /// chosen one): the meeting has been placed but its staged source is not
    /// yet removed. Every staged recording counts.
    public static func isDelivering(folderName: String, locationKey: String?,
                                    staging: MacRecordingStaging) -> Bool {
        staging.recordings().contains { staged in
            guard let marker = marker(of: staged) else { return false }
            return marker.name == folderName && Self.locationKey(of: marker, staged) == locationKey
        }
    }

    /// The same for a destination's standard location.
    public static func isDelivering(folderName: String, destination: RecordingDestination,
                                    staging: MacRecordingStaging) -> Bool {
        isDelivering(folderName: folderName, locationKey: destination.context?.rawValue, staging: staging)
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
    private static func place(hidden: URL, name: String, in parent: URL, chosenLocationKey: String?,
                              source: StagedRecording) -> URL? {
        let fm = FileManager.default
        let marker = source.folder.fileURL(deliveringMarkerName)
        for candidate in candidateNames(name) {
            let target = parent.appendingPathComponent(candidate, isDirectory: true)
            if fm.fileExists(atPath: target.path) { continue }
            do {
                try AtomicFile.write(markerText(source.destination, candidate, chosenLocationKey: chosenLocationKey), to: marker)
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

    /// The meetings folder with the standard business/ and personal/.
    public static func deliver(_ staged: StagedRecording, to root: MeetingsRoot,
                               copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                               afterRename: (URL, URL) -> Void = { _, _ in })
        -> DeliveryOutcome {
        deliver(staged, to: MeetingsLayout.standard(root.url), copy: copy, afterRename: afterRename)
    }

    /// Delivers to the destination's current folder in `layout`, decided now.
    /// `copy` is a seam for tests; the default is FileManager's copy.
    /// `afterRename` is a seam for tests, called with the source and the placed
    /// folder after the rename and before the source is removed.
    public static func deliver(_ staged: StagedRecording, to layout: MeetingsLayout,
                               copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                               afterRename: (URL, URL) -> Void = { _, _ in })
        -> DeliveryOutcome {
        let fm = FileManager.default
        guard isDirectory(layout.meetingsFolder) else { return .folderUnavailable }
        let parent: URL
        let chosenLocationKey: String?
        switch layout.target(for: staged.destination) {
        case .unavailable(let context):
            return .contextFolderUnavailable(context)
        case .folder(let url, let locationKey, let create):
            parent = url
            chosenLocationKey = (locationKey?.contains("@") ?? false) ? locationKey : nil
            if create {
                do {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                } catch {
                    return .folderUnavailable
                }
            } else if !isDirectory(parent) {
                // A chosen folder is never made: missing means unplugged or deleted.
                if let context = staged.destination.context { return .contextFolderUnavailable(context) }
                return .folderUnavailable
            }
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
        guard let placed = place(hidden: hidden, name: name, in: parent, chosenLocationKey: chosenLocationKey, source: staged) else {
            try? fm.removeItem(at: hidden)
            return .failed
        }
        // The meeting is complete in its final place: only now is the source removed.
        // A failure here is repaired by the next cleanUpIncoming.
        afterRename(source, placed)
        removeStagedSource(source)
        return .delivered(MeetingFolder(url: placed))
    }

    /// The meetings folder with the standard business/ and personal/.
    public static func deliverAll(from staging: MacRecordingStaging, to root: MeetingsRoot?,
                                  copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) })
        -> DeliveryReport {
        deliverAll(from: staging, to: root.map { MeetingsLayout.standard($0.url) }, copy: copy)
    }

    /// cleanUpIncoming, then deliver every finished staged recording in order.
    /// After the first folderUnavailable nothing more is tried. A nil layout (no
    /// usable meetings folder) delivers nothing and reports folderUnavailable
    /// when a finished recording is waiting. A recording whose context has a
    /// chosen current folder that cannot be reached, or whose marker names a
    /// chosen folder that cannot be reached, stays staged; its context goes
    /// into unavailableContexts and the pass goes on.
    ///
    /// Disfavoured so that a literal nil still means "no root" at old call sites.
    @_disfavoredOverload
    public static func deliverAll(from staging: MacRecordingStaging, to layout: MeetingsLayout?,
                                  copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) })
        -> DeliveryReport {
        guard let layout else {
            let waiting = staging.recordings().filter(\.isFinished).count
            return DeliveryReport(delivered: [], folderUnavailable: waiting > 0, failedCount: 0,
                                  waitingCount: waiting)
        }
        let orphans = cleanUpIncoming(in: layout, staging: staging)
        var delivered: [MeetingFolder] = []
        var unavailable = false
        var unavailableContexts: [MeetingContext] = []
        var failed = 0
        func noteUnavailable(_ context: MeetingContext) {
            if !unavailableContexts.contains(context) { unavailableContexts.append(context) }
        }
        for staged in staging.recordings() where staged.isFinished {
            if let marker = marker(of: staged), let key = marker.chosenLocationKey,
               layout.location(forKey: key) == nil, knows(layout, locationKey: key) {
                // Placed in a chosen folder that cannot be reached now: delivering again would make a duplicate.
                if let context = staged.destination.context { noteUnavailable(context) }
                continue
            }
            switch deliver(staged, to: layout, copy: copy) {
            case .delivered(let folder): delivered.append(folder)
            case .folderUnavailable: unavailable = true
            case .failed: failed += 1
            case .contextFolderUnavailable(let context): noteUnavailable(context)
            }
            if unavailable { break }
        }
        let waiting = staging.recordings().filter(\.isFinished).count
        return DeliveryReport(delivered: delivered, folderUnavailable: unavailable, failedCount: failed,
                              waitingCount: waiting, orphanedCount: orphans,
                              unavailableContexts: unavailableContexts)
    }

    /// True when `locationKey` names a chosen folder the layout holds, reachable or not.
    private static func knows(_ layout: MeetingsLayout, locationKey: String) -> Bool {
        for folders in layout.contexts {
            var all = folders.earlier
            if case .chosen(let chosen) = folders.current { all.append(chosen) }
            if all.contains(where: {
                MacMeetingsLocation.locationKey(context: folders.context, chosenID: $0.id) == locationKey
            }) { return true }
        }
        return false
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
        cleanUpIncoming(in: MeetingsLayout.standard(root.url), staging: staging)
    }

    /// The same over every reachable location of `layout`, earlier folders
    /// included, so a copy cut short before a folder change is still cleaned.
    /// A marker that names a chosen folder the layout holds but cannot reach
    /// is left alone with its source; one that names a chosen folder the
    /// layout no longer holds (forgotten) is removed, so the recording is
    /// delivered again to the current folder.
    @discardableResult
    public static func cleanUpIncoming(in layout: MeetingsLayout, staging: MacRecordingStaging) -> Int {
        let fm = FileManager.default
        var orphans = 0
        for location in layout.locations {
            let destination = RecordingDestination(location.context)
            let names = ((try? fm.contentsOfDirectory(atPath: location.url.path)) ?? []).sorted()
            for entry in names where entry.hasPrefix(incomingPrefix) {
                let hidden = location.url.appendingPathComponent(entry, isDirectory: true)
                guard isDirectory(hidden) else { continue }
                let name = String(entry.dropFirst(incomingPrefix.count))
                guard !name.isEmpty else { continue }
                let source = staging.parent(for: destination).appendingPathComponent(name, isDirectory: true)
                if fm.fileExists(atPath: source.path) {
                    try? fm.removeItem(at: hidden)
                } else {
                    orphans += 1
                }
            }
        }
        for staged in staging.recordings() where staged.isFinished {
            let marker = staged.folder.fileURL(deliveringMarkerName)
            // A kill during the marker write leaves a temporary file.
            removeMarkerTemporaries(in: staged.folder.url)
            let contents = (try? fm.contentsOfDirectory(atPath: staged.folder.url.path)) ?? []
            // Everything was removed but the folder: nothing to deliver.
            if contents.allSatisfy({ $0 == deliveringMarkerName }) {
                removeStagedSource(staged.folder.url)
                continue
            }
            guard let named = Self.marker(of: staged) else {
                // No marker, or one that names nothing: never delivered, whatever else exists.
                try? fm.removeItem(at: marker)
                continue
            }
            let parent: URL
            if let key = named.chosenLocationKey {
                if let location = layout.location(forKey: key) {
                    parent = location.url
                } else if knows(layout, locationKey: key) {
                    // Placed in a folder that cannot be reached now: keep the marker and the source.
                    continue
                } else {
                    // The folder was forgotten: deliver again to the current folder.
                    try? fm.removeItem(at: marker)
                    continue
                }
            } else {
                parent = staged.destination.context.map { layout.standardFolder(of: $0) } ?? layout.meetingsFolder
            }
            let final = parent.appendingPathComponent(named.name, isDirectory: true)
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
