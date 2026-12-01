import Foundation

/// How the Mac names a meeting: "business/<folder>", "personal/<folder>" or
/// "<folder>", the same key MacTranscriptionItem uses. A key that comes back
/// from the screen is parsed and checked here before any file is touched.
public enum MacMeetingsLocation {
    public static func key(for entry: LibraryEntry) -> String {
        key(folderName: entry.folder.name, context: entry.context)
    }

    public static func key(folderName: String, context: MeetingContext?) -> String {
        guard let context else { return folderName }
        return context.rawValue + "/" + folderName
    }

    /// nil unless: an optional "business/" or "personal/" prefix, then a name that is
    /// not empty, has no "/" and no NUL, does not start with ".", and (with no prefix)
    /// is not "business" or "personal".
    public static func parse(_ key: String) -> (context: MeetingContext?, name: String)? {
        if key.unicodeScalars.contains(where: { $0.value == 0 }) { return nil }
        var context: MeetingContext?
        var name = key
        for candidate in MeetingContext.allCases {
            let prefix = candidate.rawValue + "/"
            if key.hasPrefix(prefix) {
                context = candidate
                name = String(key.dropFirst(prefix.count))
                break
            }
        }
        if name.isEmpty || name.hasPrefix(".") || name.unicodeScalars.contains(where: { $0 == "/" }) { return nil }
        if context == nil, MeetingContext(rawValue: name) != nil { return nil }
        return (context, name)
    }

    /// root[/context]/name as a MeetingFolder when parse succeeds and it is an existing directory.
    public static func folder(key: String, in root: URL) -> MeetingFolder? {
        guard let parsed = parse(key) else { return nil }
        let parent = parsed.context.map { MeetingsRoot(url: root).folder(for: $0) } ?? root
        let url = parent.appendingPathComponent(parsed.name, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return MeetingFolder(url: url)
    }

    /// MeetingDeletion.sweepLeftovers in root, root/business and root/personal.
    public static func sweepDeletionLeftovers(in root: URL) {
        MeetingDeletion.sweepLeftovers(in: root)
        for context in MeetingContext.allCases {
            MeetingDeletion.sweepLeftovers(in: MeetingsRoot(url: root).folder(for: context))
        }
    }
}
