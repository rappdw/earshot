#if os(macOS)
import AppKit
import EarshotCore
import Foundation

/// How a folder is kept and opened again. The live value uses security-scoped
/// bookmarks; tests use plain paths (DEBUG only).
struct FolderBookmarks: Sendable {
    /// Bookmark data for a folder the panel returned; throws when it cannot be made.
    var make: @Sendable (URL) throws -> Data
    /// The folder a bookmark names now, and whether the bookmark is stale; nil when it does not resolve.
    var resolve: @Sendable (Data) -> (url: URL, isStale: Bool)?
    var startAccess: @Sendable (URL) -> Bool
    var stopAccess: @Sendable (URL) -> Void

    static let securityScoped = FolderBookmarks(
        make: { url in
            try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil,
                                 relativeTo: nil)
        },
        resolve: { data in
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: data,
                                     options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                     relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
            return (url: url, isStale: isStale)
        },
        startAccess: { url in url.startAccessingSecurityScopedResource() },
        stopAccess: { url in url.stopAccessingSecurityScopedResource() })

    #if DEBUG
    /// Data is the path's UTF-8; resolve is the directory at that path, never
    /// stale; startAccess returns true; stopAccess does nothing.
    static let plainPaths = FolderBookmarks(
        make: { url in Data(url.path.utf8) },
        resolve: { data in
            guard let path = String(data: data, encoding: .utf8) else { return nil }
            return (url: URL(fileURLWithPath: path, isDirectory: true), isStale: false)
        },
        startAccess: { _ in true },
        stopAccess: { _ in })
    #endif
}

/// The folders the user chose for Business and Personal: the open panel, the
/// security-scoped bookmarks in `earshot.context-folders`, and the access held
/// for each reachable folder while the app runs. Thin: the decisions are in
/// EarshotCore (ContextFolderChoice, ContextFolderList). Nothing here logs a
/// path, a name or an id.
@MainActor
final class ContextFolderAccess {
    enum Outcome: Equatable {
        case changed
        case unchanged
        /// The refusal's message, for the section.
        case refused(String)
    }

    private let preferences: any PreferenceStore
    private let bookmarks: FolderBookmarks
    private let newID: () -> String
    private let logger = AppLogger.app("context-folders")
    /// The stored list as last read or written.
    private var list = ContextFolderList.empty
    /// The folder each id is held at (access started, not yet stopped).
    private var held: [String: URL] = [:]
    private var lastUnreachableCount = 0

    /// id -> URL of the chosen folders that were reachable at the last resolve().
    private(set) var resolved: [String: URL] = [:]

    /// Reads nothing and writes nothing until a call below.
    init(preferences: any PreferenceStore, bookmarks: FolderBookmarks = .securityScoped,
         newID: @escaping () -> String = { UUID().uuidString }) {
        self.preferences = preferences
        self.bookmarks = bookmarks
        self.newID = newID
    }

    // MARK: Resolving

    /// Reads the stored list and resolves every stored bookmark. With no
    /// stored data: no access held, nothing written, returns [:].
    @discardableResult
    func resolve() -> [String: URL] {
        guard let data = preferences.data(forKey: PreferenceKey.contextFolders) else {
            for url in held.values { bookmarks.stopAccess(url) }
            held = [:]
            list = .empty
            resolved = [:]
            lastUnreachableCount = 0
            return resolved
        }
        var next = ContextFolderList.decode(data)
        var reached: [String: URL] = [:]
        var nowHeld: [String: URL] = [:]
        var unreachable = 0
        var changed = false
        let fileManager = FileManager.default
        for entry in next.entries {
            let folders = (entry.current.map { [$0] } ?? []) + entry.earlier
            for folder in folders {
                guard let found = bookmarks.resolve(folder.bookmark),
                      !MeetingsFolderLocation.isInTrash(found.url) else {
                    unreachable += 1
                    continue
                }
                let url = found.url
                let path = url.standardizedFileURL.path
                var startedHere = false
                if let existing = held[folder.id], existing.standardizedFileURL.path == path {
                    // Already held at this place: keep that access, start none.
                } else if bookmarks.startAccess(url) {
                    startedHere = true
                } else {
                    unreachable += 1
                    continue
                }
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else {
                    if startedHere { bookmarks.stopAccess(url) }
                    unreachable += 1
                    continue
                }
                reached[folder.id] = url
                nowHeld[folder.id] = startedHere ? url : (held[folder.id] ?? url)
                if found.isStale, let fresh = try? bookmarks.make(url) {
                    let shown = MeetingsFolderLocation.displayPath(url, home: MeetingsFolderAccess.realHomeDirectory())
                    next = next.replacingBookmark(id: folder.id, bookmark: fresh, path: shown)
                    changed = true
                }
            }
        }
        // New access was started before any old access is stopped.
        for (id, url) in held {
            if let kept = nowHeld[id], kept.standardizedFileURL.path == url.standardizedFileURL.path { continue }
            bookmarks.stopAccess(url)
        }
        held = nowHeld
        if changed { preferences.set(next.encoded(), forKey: PreferenceKey.contextFolders) }
        list = next
        resolved = reached
        if unreachable != lastUnreachableCount {
            lastUnreachableCount = unreachable
            logger.info("context folder unreachable \(unreachable)")
        }
        return resolved
    }

    /// The stored list as last read or written, over `meetingsFolder`, with
    /// `resolved`. Resolves nothing. Before the first resolve() it is the
    /// standard layout.
    func layout(meetingsFolder: URL) -> MeetingsLayout {
        list.layout(meetingsFolder: meetingsFolder, resolved: resolved)
    }

    // MARK: Choosing

    /// The open panel. nil when cancelled.
    func pickFolder(for context: MeetingContext, layout: MeetingsLayout) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder for \(context.title) meetings."
        var start = layout.meetingsFolder
        var isDirectory: ObjCBool = false
        if case .chosen(let chosen) = layout.folders(of: context).current, let url = chosen.url {
            start = url
        } else if FileManager.default.fileExists(atPath: layout.standardFolder(of: context).path,
                                                 isDirectory: &isDirectory), isDirectory.boolValue {
            start = layout.standardFolder(of: context)
        }
        panel.directoryURL = start
        guard panel.runModal() == .OK else { return nil }
        return panel.urls.first
    }

    /// Checks `url` and applies the decision. Writes the list and calls
    /// resolve() only on .changed.
    func adopt(_ url: URL, for context: MeetingContext, layout: MeetingsLayout) -> Outcome {
        let started = bookmarks.startAccess(url)
        defer { if started { bookmarks.stopAccess(url) } }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            return refused(.notWritable, for: context)
        }
        let shown = MeetingsFolderLocation.displayPath(url, home: MeetingsFolderAccess.realHomeDirectory())
        var next = list
        switch ContextFolderChoice.decide(url, for: context, layout: layout) {
        case .refused(let reason):
            return refused(reason, for: context)
        case .unchanged:
            return .unchanged
        case .standard:
            next = next.settingStandard(for: context)
        case .reselect(let earlierID):
            next = next.reselecting(earlierID: earlierID, for: context)
            if let fresh = try? bookmarks.make(url) {
                next = next.replacingBookmark(id: earlierID, bookmark: fresh, path: shown)
            }
        case .new:
            guard let data = try? bookmarks.make(url) else { return refused(.notKept, for: context) }
            let folder = StoredContextFolder(id: next.newID(random: newID), bookmark: data, path: shown)
            next = next.choosing(folder, for: context)
        }
        preferences.set(next.encoded(), forKey: PreferenceKey.contextFolders)
        list = next
        resolve()
        logger.info("context folder chosen")
        return .changed
    }

    private func refused(_ reason: ContextFolderRefusal, for context: MeetingContext) -> Outcome {
        logger.info("context folder refused")
        return .refused(reason.message(for: context))
    }

    // MARK: Forgetting

    /// Forgets an earlier folder; stops its access. True when the list changed.
    @discardableResult
    func remove(earlierID: String) -> Bool {
        store(list.removing(earlierID: earlierID))
    }

    /// Forgets these earlier folders; stops their access. True when the list changed.
    @discardableResult
    func prune(emptyEarlierIDs: Set<String>) -> Bool {
        let before = earlierCount(list)
        let changed = store(list.pruning(emptyEarlierIDs: emptyEarlierIDs))
        if changed { logger.info("earlier folder dropped \(before - earlierCount(list))") }
        return changed
    }

    private func earlierCount(_ list: ContextFolderList) -> Int {
        list.entries.reduce(0) { $0 + $1.earlier.count }
    }

    /// Writes `next` when it differs from the stored list, then resolves again
    /// so access to a forgotten folder is stopped.
    private func store(_ next: ContextFolderList) -> Bool {
        guard next != list else { return false }
        preferences.set(next.encoded(), forKey: PreferenceKey.contextFolders)
        list = next
        resolve()
        return true
    }
}

#if DEBUG
extension ContextFolderAccess {
    /// An access over plain paths and an in-memory store. Ids are 1, 2, ... as 12 hex digits.
    static func forTesting(preferences: MemoryPreferenceStore = MemoryPreferenceStore()) -> ContextFolderAccess {
        var counter = 0
        return ContextFolderAccess(preferences: preferences, bookmarks: .plainPaths, newID: {
            counter += 1
            return String(format: "%012lx", counter)
        })
    }

    /// Resolves, then adopts `folder` for the context ("business" or "personal")
    /// over `meetingsRoot`. The refusal's message, or nil for changed or unchanged.
    func chooseForTesting(context: String, folder: URL, meetingsRoot: URL) -> String? {
        guard let value = MeetingContext(rawValue: context) else { return "unknown context" }
        resolve()
        if case .refused(let message) = adopt(folder, for: value, layout: layout(meetingsFolder: meetingsRoot)) {
            return message
        }
        return nil
    }

    /// The id of the context's current chosen folder, nil for the standard one.
    func currentIDForTesting(context: String) -> String? {
        MeetingContext(rawValue: context).flatMap { list.entry(for: $0).current?.id }
    }

    /// The ids of the context's earlier folders, in stored order.
    func earlierIDsForTesting(context: String) -> [String] {
        MeetingContext(rawValue: context).map { list.entry(for: $0).earlier.map(\.id) } ?? []
    }

    /// The raw stored preference.
    var storedDataForTesting: Data? { preferences.data(forKey: PreferenceKey.contextFolders) }

    /// The number of folders whose access is held.
    var heldCountForTesting: Int { held.count }
}
#endif
#endif
