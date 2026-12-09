import Foundation

/// Why a folder cannot be chosen. The messages are fixed sentences; only a
/// context's title is placed in one. No case carries a path.
public enum ContextFolderRefusal: Sendable, Equatable {
    /// The app checks these two before `decide` runs.
    case notWritable, notKept
    case inTrash, meetingsFolder
    case otherContext(MeetingContext)
    case isMeeting, insideMeetingsFolder
    case insideContextFolder(MeetingContext)
    case holdsOtherFolders
    /// For the meetings folder chooser in Settings.
    case meetingsFolderOverlapsContext(MeetingContext)

    /// The plain message for choosing a folder for `context` (nil when no
    /// context applies, as for the meetings folder chooser).
    public func message(for context: MeetingContext?) -> String {
        switch self {
        case .notWritable:
            return "\(AppName.display) cannot write to this folder. Choose another folder."
        case .notKept:
            return "\(AppName.display) could not keep access to this folder. Choose it again."
        case .inTrash:
            return "This folder is in the Trash. Choose another folder."
        case .meetingsFolder:
            guard let context else { return "This is the meetings folder. Choose a folder of its own." }
            return "This is the meetings folder. Choose a folder of its own for \(context.title) meetings."
        case .otherContext(let other):
            guard let context else { return "This folder is used for \(other.title) meetings. Choose a different folder." }
            return "This folder is used for \(other.title) meetings. Choose a different folder for \(context.title) meetings."
        case .isMeeting:
            return "This folder is a meeting, or is inside one. Choose the folder that holds your meetings."
        case .insideMeetingsFolder:
            guard let context else { return "This folder is inside the meetings folder. Choose a folder outside it." }
            return "This folder is inside the meetings folder. Choose a folder outside it, or the meetings folder's own \(context.rawValue) folder."
        case .insideContextFolder(let inner):
            return "This folder is inside the folder for \(inner.title) meetings. Choose a folder outside it."
        case .holdsOtherFolders:
            return "This folder holds the meetings folder or another folder \(AppName.display) uses. Choose another folder."
        case .meetingsFolderOverlapsContext(let other):
            return "This folder overlaps the folder for \(other.title) meetings. Choose another meetings folder."
        }
    }
}

public enum ContextFolderDecision: Sendable, Equatable {
    /// It is the folder the context already uses.
    case unchanged
    /// It is the context's standard folder: go back to it.
    case standard
    /// It is one of the context's earlier folders: make it current again.
    case reselect(earlierID: String)
    /// A folder to add to the list.
    case new
    case refused(ContextFolderRefusal)
}

/// The rules for choosing a folder for a context. They keep every folder the
/// library scans apart from the others, except the standard folders inside the
/// meetings folder, so one folder has one key and the meetings folder's
/// pass-over of business/ and personal/ stays the only one.
///
/// Folders are compared with symbolic links resolved, by path components,
/// case-insensitively (APFS is by default; on a case-sensitive volume this can
/// only refuse more). A folder that cannot be reached has no URL and is not
/// compared.
public enum ContextFolderChoice {
    /// `candidate` is the folder the panel returned (it exists). `layout` is
    /// resolved now. `hasMeetingMarker` says whether a folder holds a file that
    /// makes it a meeting; the default looks for MeetingLibrary.meetingMarkerFiles.
    public static func decide(_ candidate: URL, for context: MeetingContext, layout: MeetingsLayout,
                              hasMeetingMarker: (URL) -> Bool = defaultHasMeetingMarker) -> ContextFolderDecision {
        if MeetingsFolderLocation.isInTrash(candidate) { return .refused(.inTrash) }
        let path = components(candidate)
        let own = layout.folders(of: context)
        if path == components(layout.meetingsFolder) { return .refused(.meetingsFolder) }
        if path == standard(layout, context) {
            return own.current == .standard ? .unchanged : .standard
        }
        if case .chosen(let chosen) = own.current, let url = chosen.url, path == components(url) { return .unchanged }
        if let match = own.earlier.first(where: { $0.url.map(components) == path }) {
            return .reselect(earlierID: match.id)
        }
        for other in layout.contexts where other.context != context {
            if path == standard(layout, other.context) || reachable(other).contains(where: { components($0) == path }) {
                return .refused(.otherContext(other.context))
            }
        }
        if hasMeetingMarkerAbove(candidate, hasMeetingMarker) { return .refused(.isMeeting) }
        if isInside(path, of: components(layout.meetingsFolder)) { return .refused(.insideMeetingsFolder) }
        for folders in layout.contexts {
            if reachable(folders).contains(where: { isInside(path, of: components($0)) }) {
                return .refused(.insideContextFolder(folders.context))
            }
        }
        let known = [layout.meetingsFolder] + layout.contexts.flatMap(reachable)
        if known.contains(where: { isInside(components($0), of: path) }) { return .refused(.holdsOtherFolders) }
        return .new
    }

    /// For the meetings folder chooser in Settings: a meetings folder that
    /// equals, is inside, or holds a reachable chosen folder of any context is refused.
    public static func meetingsFolderRefusal(_ candidate: URL, layout: MeetingsLayout) -> ContextFolderRefusal? {
        let path = components(candidate)
        for folders in layout.contexts {
            for url in reachable(folders) {
                let other = components(url)
                if path == other || isInside(path, of: other) || isInside(other, of: path) {
                    return .meetingsFolderOverlapsContext(folders.context)
                }
            }
        }
        return nil
    }

    /// True when `url` holds a file named in MeetingLibrary.meetingMarkerFiles.
    public static func defaultHasMeetingMarker(_ url: URL) -> Bool {
        MeetingLibrary.meetingMarkerFiles.contains { name in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path,
                                                  isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }

    // MARK: Helpers

    /// The URLs of a context's chosen folders that can be reached, current first.
    private static func reachable(_ folders: ContextFolders) -> [URL] {
        var out: [URL] = []
        if case .chosen(let chosen) = folders.current, let url = chosen.url { out.append(url) }
        out.append(contentsOf: folders.earlier.compactMap(\.url))
        return out
    }

    /// The standard folder of a context as components. The meetings folder is
    /// resolved and the name appended, since the folder itself may not exist yet.
    private static func standard(_ layout: MeetingsLayout, _ context: MeetingContext) -> [String] {
        components(layout.meetingsFolder) + [context.rawValue]
    }

    private static func components(_ url: URL) -> [String] {
        url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
    }

    /// `path` is strictly under `parent`.
    private static func isInside(_ path: [String], of parent: [String]) -> Bool {
        path.count > parent.count && Array(path[..<parent.count]) == parent
    }

    /// The folder or any of its ancestors, up to the root, has a meeting marker.
    private static func hasMeetingMarkerAbove(_ url: URL, _ hasMarker: (URL) -> Bool) -> Bool {
        var current = url.standardizedFileURL
        while true {
            if hasMarker(current) { return true }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path || current.path == "/" { return false }
            current = parent
        }
    }
}
