import Foundation

/// A line of Settings for one context.
public struct ContextFolderRow: Sendable, Equatable {
    public let context: MeetingContext
    /// "Business folder"
    public let title: String
    /// The display path of the current folder ("~/Notes/meetings/business").
    public let path: String
    /// The current folder is one the user chose and it cannot be reached.
    public let isMissing: Bool

    public init(context: MeetingContext, title: String, path: String, isMissing: Bool) {
        self.context = context
        self.title = title
        self.path = path
        self.isMissing = isMissing
    }
}

/// An earlier folder that cannot be reached, with a Remove button in Settings.
public struct UnreachableFolderRow: Sendable, Equatable, Identifiable {
    /// The chosen id, for Remove.
    public let id: String
    /// "Earlier Business folder ~/Work/Old cannot be found."
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

public enum ContextFolderRows {
    /// One row per context, in MeetingContext.allCases order. `home` is for the
    /// display paths of standard folders and of reachable chosen ones.
    public static func rows(layout: MeetingsLayout, home: URL) -> [ContextFolderRow] {
        layout.contexts.map { folders in
            let path: String
            var missing = false
            switch folders.current {
            case .standard:
                path = MeetingsFolderLocation.displayPath(layout.standardFolder(of: folders.context), home: home)
            case .chosen(let chosen):
                if let url = chosen.url {
                    path = MeetingsFolderLocation.displayPath(url, home: home)
                } else {
                    path = chosen.displayPath
                    missing = true
                }
            }
            return ContextFolderRow(context: folders.context, title: "\(folders.context.title) folder",
                                    path: path, isMissing: missing)
        }
    }

    /// One line per earlier folder that cannot be reached, in the layout's order.
    public static func unreachableEarlier(layout: MeetingsLayout) -> [UnreachableFolderRow] {
        layout.unreachableFolders().filter { !$0.isCurrent }.map { item in
            UnreachableFolderRow(
                id: item.folder.id,
                text: "Earlier \(item.context.title) folder \(item.folder.displayPath) cannot be found.")
        }
    }
}

public enum ContextFolderNotice {
    /// One line per context whose current folder is chosen and cannot be
    /// reached, in MeetingContext.allCases order.
    public static func libraryLines(layout: MeetingsLayout) -> [String] {
        layout.unreachableFolders().filter(\.isCurrent).map { item in
            "The \(item.context.title) folder (\(item.folder.displayPath)) cannot be found. "
                + "Reconnect its disk, or choose the folder again in Settings. "
                + "Recording to \(item.context.title) is off until then."
        }
    }

    /// The record panel's line for `destination`, or nil when its folder is usable.
    public static func recordLine(layout: MeetingsLayout, destination: RecordingDestination) -> String? {
        guard let context = destination.context,
              let item = layout.unreachableFolders().first(where: { $0.isCurrent && $0.context == context })
        else { return nil }
        return "The \(context.title) folder (\(item.folder.displayPath)) cannot be found. "
            + "Choose another place in Save to, or reconnect the disk."
    }

    /// Shown while a finished recording waits for a chosen folder that cannot
    /// be reached. MacRecordingNotice.waitingForContextFolder shows it.
    public static let waitingForContextFolder =
        "A recording is kept in \(AppName.display) because its folder cannot be found. "
        + "\(AppName.display) moves it there when the folder is back, or after you choose the folder again in Settings."
}
