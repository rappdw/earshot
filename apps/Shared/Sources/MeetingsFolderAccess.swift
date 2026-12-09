#if os(macOS)
import AppKit
import EarshotCore
import Foundation

/// The Mac meetings folder: the open panel, the security-scoped bookmark and
/// the access that is held while the app runs. Thin: the decisions are in
/// EarshotCore's MeetingsFolderLocation and MeetingsFolderStatus.
@MainActor
final class MeetingsFolderAccess {
    enum Choice {
        case chosen(url: URL, path: String, bookmark: Data)
        case failed(SetupIssue)
    }

    private let preferences: UserDefaults
    /// The resolved folder, with access started and held for the process.
    private(set) var current: URL?

    init(preferences: UserDefaults) {
        self.preferences = preferences
    }

    /// Resolves the stored bookmark, starts access to the new folder, then
    /// stops access to the previous one (so a transcription that writes into
    /// the folder at this moment never finds itself without access), and
    /// replaces a stale bookmark.
    func restore() -> MeetingsFolderStatus {
        let previous = current
        let bookmark = StoredConfiguration.meetingsFolderBookmark(in: preferences)
        guard let bookmark else {
            release(previous)
            return MeetingsFolderStatus.from(platform: .mac, bookmark: nil, resolution: nil)
        }
        var isStale = false
        let resolution: BookmarkResolution
        do {
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            if MeetingsFolderLocation.isInTrash(url) {
                // A folder that was moved to the Trash is gone: no access, no new bookmark.
                release(previous)
                resolution = .failed
            } else {
                let granted = url.startAccessingSecurityScopedResource()
                previous?.stopAccessingSecurityScopedResource()
                current = granted ? url : nil
                resolution = .resolved(isStale: isStale, accessGranted: granted)
                if MeetingsFolderLocation.needsBookmarkRefresh(resolution) {
                    refreshBookmark(of: url)
                }
            }
        } catch {
            release(previous)
            resolution = .failed
        }
        return MeetingsFolderStatus.from(platform: .mac, bookmark: bookmark, resolution: resolution)
    }

    /// Stops access to the previous folder and holds none.
    private func release(_ previous: URL?) {
        previous?.stopAccessingSecurityScopedResource()
        current = nil
    }

    /// Resolves the bookmark again (so a folder moved on the same volume is
    /// followed and a deleted one is noticed), then returns the folder when it
    /// is available and an existing directory, else nil.
    func usableRoot() -> URL? {
        guard restore() == .available, let url = current else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return url
    }

    /// Asks for a folder. nil when the person cancels.
    func choose() -> Choice? {
        let home = Self.realHomeDirectory()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder where \(AppInfo.displayName) keeps your meetings. The command-line tool uses ~/Notes/meetings."
        panel.directoryURL = MeetingsFolderLocation.panelStartDirectory(home: home) { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        guard panel.runModal() == .OK, let url = panel.urls.first else { return nil }

        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            return .failed(.meetingsFolderNotWritable)
        }
        do {
            let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
            return .chosen(url: url, path: MeetingsFolderLocation.displayPath(url, home: home), bookmark: data)
        } catch {
            return .failed(.meetingsFolderNotKept)
        }
    }

    /// Keeps the bookmark, then resolves it and holds access.
    func store(bookmark: Data) -> MeetingsFolderStatus {
        preferences.set(bookmark, forKey: PreferenceKey.meetingsFolderBookmark)
        return restore()
    }

    /// The user's real home directory. A sandboxed app's own home is its
    /// container.
    static func realHomeDirectory() -> URL {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    #if DEBUG
    /// Holds `url` as the folder without a bookmark, for tests.
    func useFolderForTesting(_ url: URL?) {
        current = url
    }
    #endif

    /// A failed refresh keeps the old bookmark; the folder still works this session.
    private func refreshBookmark(of url: URL) {
        guard let fresh = try? url.bookmarkData(options: [.withSecurityScope],
                                                includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return }
        preferences.set(fresh, forKey: PreferenceKey.meetingsFolderBookmark)
    }
}
#endif
