import Foundation

/// How a summarizer finds a meeting by key. The iPhone's meetings are folders
/// of one root named by their folder name; the Mac's are keyed by context too.
public struct MeetingLocator: Sendable {
    /// The meetings folder now; nil when there is none.
    public let root: @Sendable () async -> URL?
    public let key: @Sendable (LibraryEntry) -> String
    public let folder: @Sendable (String, URL) -> MeetingFolder?

    public init(root: @escaping @Sendable () async -> URL?,
                key: @escaping @Sendable (LibraryEntry) -> String,
                folder: @escaping @Sendable (String, URL) -> MeetingFolder?) {
        self.root = root
        self.key = key
        self.folder = folder
    }

    /// root fixed; key = entry.folder.name; folder = PhoneMeetingsLocation.folder(named:in:).
    public static func phone(root: URL) -> MeetingLocator {
        MeetingLocator(root: { root }, key: { $0.folder.name },
                       folder: { name, root in PhoneMeetingsLocation.folder(named: name, in: root) })
    }

    /// key = MacMeetingsLocation.key(for:); folder = MacMeetingsLocation.folder(key:in:).
    public static func mac(root: @escaping @Sendable () async -> URL?) -> MeetingLocator {
        MeetingLocator(root: root, key: { MacMeetingsLocation.key(for: $0) },
                       folder: { key, root in MacMeetingsLocation.folder(key: key, in: root) })
    }
}
