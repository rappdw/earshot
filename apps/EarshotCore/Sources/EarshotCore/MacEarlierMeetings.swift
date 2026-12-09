import Foundation

/// What is in a context's earlier folders (DESIGN 4.5, step 24s).
public enum EarlierMeetings {
    /// One scan of every context's reachable earlier folders
    /// (`layout.earlierLocations(of:)` for each MeetingContext, in allCases
    /// order). Per context, the sum of `listedCounts` over its earlier
    /// locations; every context is present (0 when none). Throws only
    /// CancellationError, from the scan.
    public static func counts(layout: MeetingsLayout, timeZone: TimeZone,
                              isCancelled: () -> Bool = { Task.isCancelled }) throws -> [MeetingContext: Int] {
        let earlier = MeetingContext.allCases.map { ($0, layout.earlierLocations(of: $0)) }
        let scan = try MeetingLibrary(locations: earlier.flatMap(\.1), timeZone: timeZone)
            .scan(isCancelled: isCancelled)
        var out: [MeetingContext: Int] = [:]
        for (context, locations) in earlier {
            out[context] = locations.reduce(0) { $0 + (scan.listedCounts[$1.id] ?? 0) }
        }
        return out
    }

    /// The last path component of the context's current folder, shown in the
    /// prompt and the result. When the current folder is chosen and cannot be
    /// reached: the last component of its display path. Shown verbatim, never logged.
    public static func destinationName(layout: MeetingsLayout, context: MeetingContext) -> String {
        switch layout.target(for: .context(context)) {
        case .folder(let url, _, _):
            return url.standardizedFileURL.lastPathComponent
        case .unavailable:
            if case .chosen(let chosen) = layout.folders(of: context).current {
                return chosen.displayPath.split(separator: "/", omittingEmptySubsequences: true).last
                    .map(String.init) ?? chosen.displayPath
            }
            return context.rawValue
        }
    }
}

/// One earlier folder with meetings in it.
public struct EarlierMeetingsFolder: Sendable, Equatable {
    public let location: LibraryLocation
    /// MeetingsFolderLocation.displayPath(location.url, home:). Shown, never logged.
    public let displayPath: String
    /// Keys of the meetings the scan found in this folder, by folder name
    /// ascending (Unicode scalar order).
    public let keys: [String]

    public init(location: LibraryLocation, displayPath: String, keys: [String]) {
        self.location = location
        self.displayPath = displayPath
        self.keys = keys
    }
}

public struct EarlierMeetingsPlan: Sendable, Equatable {
    public let context: MeetingContext
    /// The last path component of the context's current folder; when the
    /// current folder is chosen and cannot be reached, of its display path.
    /// Shown verbatim, never logged.
    public let destinationName: String
    /// In `earlierLocations(of:)` order; folders with no meetings are left out.
    public let folders: [EarlierMeetingsFolder]
    /// key -> the entry's title (stripped, non-empty), else the folder name.
    public let titles: [String: String]

    public init(context: MeetingContext, destinationName: String,
                folders: [EarlierMeetingsFolder], titles: [String: String]) {
        self.context = context
        self.destinationName = destinationName
        self.folders = folders
        self.titles = titles
    }

    public var keys: [String] { folders.flatMap(\.keys) }
    public var total: Int { folders.reduce(0) { $0 + $1.keys.count } }

    private static func scalarsPrecede(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars) { $0.value < $1.value }
    }

    /// Scans only `layout.earlierLocations(of: context)`. Throws only CancellationError.
    public static func make(layout: MeetingsLayout, context: MeetingContext, timeZone: TimeZone, home: URL,
                            isCancelled: () -> Bool = { Task.isCancelled }) throws -> EarlierMeetingsPlan {
        let locations = layout.earlierLocations(of: context)
        let scan = try MeetingLibrary(locations: locations, timeZone: timeZone).scan(isCancelled: isCancelled)
        var folders: [EarlierMeetingsFolder] = []
        var titles: [String: String] = [:]
        for location in locations {
            let found = scan.entries
                .filter { $0.locationKey == location.locationKey }
                .sorted { Self.scalarsPrecede($0.folder.name, $1.folder.name) }
            if found.isEmpty { continue }
            var keys: [String] = []
            for entry in found {
                let key = MacMeetingsLocation.key(for: entry)
                keys.append(key)
                titles[key] = entry.title.flatMap { $0.isEmpty ? nil : $0 } ?? entry.folder.name
            }
            folders.append(EarlierMeetingsFolder(
                location: location, displayPath: MeetingsFolderLocation.displayPath(location.url, home: home),
                keys: keys))
        }
        return EarlierMeetingsPlan(context: context, destinationName: EarlierMeetings.destinationName(layout: layout, context: context),
                                    folders: folders, titles: titles)
    }
}

public enum EarlierMeetingsStop: Sendable, Equatable {
    /// An import began writing during the run.
    case importing
    /// The running task was cancelled.
    case cancelled
}

public struct EarlierMeetingsReport: Sendable, Equatable {
    public let context: MeetingContext
    public let destinationName: String
    /// N: every meeting in the plan, other-volume folders' meetings included.
    public let total: Int
    public let moved: [MacMeetingMoved]
    /// Keys the mover found alreadyThere (counted as moved).
    public let unchanged: [String]
    /// In run order. Never .otherVolume (folder lines instead) or .alreadyThere.
    public let refused: [MacMeetingMoveRefusal]
    /// Display paths of the earlier folders found on another volume, in plan order.
    public let otherVolumeFolders: [String]
    /// Set when the run stopped between meetings.
    public let stop: EarlierMeetingsStop?
    /// Set when nothing was tried: .destinationUnavailable or .beingImported.
    public let refusedWhole: MacMeetingMoveError?
    /// Old key -> title, for the moved meetings.
    public let movedTitles: [String: String]

    public init(context: MeetingContext, destinationName: String, total: Int,
                moved: [MacMeetingMoved] = [], unchanged: [String] = [],
                refused: [MacMeetingMoveRefusal] = [], otherVolumeFolders: [String] = [],
                stop: EarlierMeetingsStop? = nil, refusedWhole: MacMeetingMoveError? = nil,
                movedTitles: [String: String] = [:]) {
        self.context = context
        self.destinationName = destinationName
        self.total = total
        self.moved = moved
        self.unchanged = unchanged
        self.refused = refused
        self.otherVolumeFolders = otherVolumeFolders
        self.stop = stop
        self.refusedWhole = refusedWhole
        self.movedTitles = movedTitles
    }

    /// M: moved plus unchanged.
    public var movedCount: Int { moved.count + unchanged.count }

    private static func line(_ title: String, _ text: String) -> String {
        "\u{201C}\(title)\u{201D}: \(text)"
    }

    /// Always a text: the whole refusal, "nothing to move", or the count line
    /// followed by a line per refusal, stale record, other-volume folder and stop.
    public var message: String {
        if let refusedWhole { return refusedWhole.message }
        if total == 0 { return EarlierMeetingsText.nothingToMove(context) }
        var lines = ["Moved \(movedCount) of \(total) meetings to \(destinationName)."]
        for refusal in refused { lines.append(Self.line(refusal.title, refusal.error.message)) }
        for item in moved where !item.recordUpdated {
            let title = movedTitles[item.oldKey] ?? item.oldKey
            lines.append(Self.line(title, "moved, but its meeting.json still names the old context."))
        }
        for path in otherVolumeFolders {
            lines.append(EarlierMeetingsText.otherVolumeLine(context: context, displayPath: path))
        }
        switch stop {
        case .importing?: lines.append(EarlierMeetingsText.stoppedForImport)
        case .cancelled?: lines.append(EarlierMeetingsText.stoppedCancelled)
        case nil: break
        }
        return lines.joined(separator: "\n")
    }

    /// `keys` with each moved oldKey replaced by its newKey; other keys kept.
    public func followingSelection(_ keys: Set<String>) -> Set<String> {
        var out = keys
        for item in moved where out.remove(item.oldKey) != nil { out.insert(item.newKey) }
        return out
    }
}

/// Moves a context's earlier meetings into its current folder, one at a time,
/// with step 24k's mover (one rename(2) each, 24k's refusals in 24k's order).
/// Never copies, never deletes, never removes a folder. A quit or crash between
/// meetings leaves every meeting in exactly one place, and a second run takes
/// only what is left.
public struct MacEarlierMeetingsMover: Sendable {
    private let mover: MacMeetingMover
    private let layout: MeetingsLayout
    private let sameVolume: @Sendable (URL, URL) -> Bool

    /// `mover` and `layout` must be built from the same layout snapshot.
    /// `sameVolume(folder, destination)` is the seam for the volume rule.
    public init(mover: MacMeetingMover, layout: MeetingsLayout,
                sameVolume: @escaping @Sendable (URL, URL) -> Bool = { MacEarlierMeetingsMover.sameVolume($0, $1) }) {
        self.mover = mover
        self.layout = layout
        self.sameVolume = sameVolume
    }

    /// Runs `plan`. Never throws. `isImporting` is asked before the first
    /// meeting and before each later one. `progress(done, total)` is called
    /// after each meeting tried, and once per skipped other-volume folder.
    public func run(_ plan: EarlierMeetingsPlan,
                    isImporting: @escaping @Sendable () async -> Bool = { false },
                    progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }) async -> EarlierMeetingsReport {
        let destination = RecordingDestination.context(plan.context)
        let total = plan.total
        func whole(_ error: MacMeetingMoveError) -> EarlierMeetingsReport {
            EarlierMeetingsReport(context: plan.context, destinationName: plan.destinationName, total: total,
                                  refusedWhole: error)
        }
        if let refusal = mover.destinationRefusal(destination) { return whole(refusal) }
        if await isImporting() { return whole(.beingImported) }
        guard total > 0 else {
            return EarlierMeetingsReport(context: plan.context, destinationName: plan.destinationName, total: 0)
        }
        guard case .folder(let destinationURL, _, _) = layout.target(for: destination) else {
            return whole(.destinationUnavailable)
        }

        var moved: [MacMeetingMoved] = []
        var unchanged: [String] = []
        var refused: [MacMeetingMoveRefusal] = []
        var otherVolume: [String] = []
        var titles: [String: String] = [:]
        var stop: EarlierMeetingsStop?
        var done = 0
        var triedAny = false

        folders: for folder in plan.folders {
            if !sameVolume(folder.location.url, destinationURL) {
                otherVolume.append(folder.displayPath)
                done += folder.keys.count
                await progress(done, total)
                continue folders
            }
            for (index, key) in folder.keys.enumerated() {
                if Task.isCancelled {
                    stop = .cancelled
                    break folders
                }
                if triedAny, await isImporting() {
                    stop = .importing
                    break folders
                }
                triedAny = true
                let title = plan.titles[key] ?? key
                var leaveFolder = false
                do {
                    let result = try await mover.move(key: key, to: destination)
                    moved.append(result)
                    titles[key] = title
                    done += 1
                } catch let error as MacMeetingMoveError {
                    switch error {
                    case .alreadyThere:
                        unchanged.append(key)
                        done += 1
                    case .otherVolume:
                        // The first rename found the folder is on another volume.
                        otherVolume.append(folder.displayPath)
                        done += folder.keys.count - index
                        leaveFolder = true
                    default:
                        refused.append(MacMeetingMoveRefusal(key: key, title: title, error: error))
                        done += 1
                    }
                } catch {
                    refused.append(MacMeetingMoveRefusal(key: key, title: title, error: .couldNotMove))
                    done += 1
                }
                await progress(done, total)
                if leaveFolder { continue folders }
            }
        }
        return EarlierMeetingsReport(
            context: plan.context, destinationName: plan.destinationName, total: total, moved: moved,
            unchanged: unchanged, refused: refused, otherVolumeFolders: otherVolume, stop: stop,
            movedTitles: titles)
    }

    /// stat(2) st_dev of `folder` and of `destination` (its parent when
    /// `destination` does not exist) compared. True when either cannot be read,
    /// so the rename decides.
    public static func sameVolume(_ folder: URL, _ destination: URL) -> Bool {
        var source = stat()
        guard stat(folder.path, &source) == 0 else { return true }
        var target = stat()
        if stat(destination.path, &target) != 0 {
            guard stat(destination.deletingLastPathComponent().path, &target) == 0 else { return true }
        }
        return source.st_dev == target.st_dev
    }
}
