import Foundation

public enum BookmarkResolution: Sendable, Equatable {
    case resolved(isStale: Bool, accessGranted: Bool)
    case failed                                  // resolving threw
}

public enum MeetingsFolderStatus: Sendable, Equatable {
    case notNeeded      // iPhone
    case notChosen      // Mac, no bookmark stored
    case available
    case unavailable    // the bookmark did not resolve, or access was refused

    public static func from(platform: AppPlatform, bookmark: Data?,
                            resolution: BookmarkResolution?) -> MeetingsFolderStatus {
        guard platform == .mac else { return .notNeeded }
        guard bookmark != nil else { return .notChosen }
        switch resolution {
        case .resolved(_, let accessGranted) where accessGranted: return .available
        case .resolved, .failed, .none: return .unavailable
        }
    }
}

public enum MeetingsFolderLocation {
    public static let defaultRelativePath = "Notes/meetings"

    public static func defaultFolder(home: URL) -> URL {
        home.appendingPathComponent("Notes", isDirectory: true)
            .appendingPathComponent("meetings", isDirectory: true)
    }

    /// home/Notes/meetings when isDirectory says so, else home/Notes when it
    /// does, else home.
    public static func panelStartDirectory(home: URL, isDirectory: (URL) -> Bool) -> URL {
        let meetings = defaultFolder(home: home)
        if isDirectory(meetings) { return meetings }
        let notes = home.appendingPathComponent("Notes", isDirectory: true)
        if isDirectory(notes) { return notes }
        return home
    }

    /// "~" plus the rest when the folder is home or under it (whole path
    /// components), else the full path.
    public static func displayPath(_ folder: URL, home: URL) -> String {
        let target = folder.standardizedFileURL.pathComponents
        let base = home.standardizedFileURL.pathComponents
        guard target.count >= base.count, Array(target[..<base.count]) == base else {
            return folder.standardizedFileURL.path
        }
        let rest = target[base.count...]
        return rest.isEmpty ? "~" : "~/" + rest.joined(separator: "/")
    }

    /// The bookmark resolved with access but is stale, so it should be re-created.
    public static func needsBookmarkRefresh(_ resolution: BookmarkResolution) -> Bool {
        resolution == .resolved(isStale: true, accessGranted: true)
    }

    /// True when a path component is exactly ".Trash" or ".Trashes".
    public static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }
}
