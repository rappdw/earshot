import Foundation

/// How a summarizer finds a meeting by key. The iPhone's meetings are folders
/// of one root named by their folder name; the Mac's are keyed by location too.
public struct MeetingLocator: Sendable {
    /// Where meetings are now; nil when there is no meetings folder.
    public let layout: @Sendable () async -> MeetingsLayout?
    public let key: @Sendable (LibraryEntry) -> String
    public let folder: @Sendable (String, MeetingsLayout) -> MeetingFolder?

    public init(layout: @escaping @Sendable () async -> MeetingsLayout?,
                key: @escaping @Sendable (LibraryEntry) -> String,
                folder: @escaping @Sendable (String, MeetingsLayout) -> MeetingFolder?) {
        self.layout = layout
        self.key = key
        self.folder = folder
    }

    /// layout fixed and standard; key = entry.folder.name; folder = PhoneMeetingsLocation.folder(named:in:).
    public static func phone(root: URL) -> MeetingLocator {
        MeetingLocator(layout: { .standard(root) }, key: { $0.folder.name },
                       folder: { name, layout in PhoneMeetingsLocation.folder(named: name, in: layout.meetingsFolder) })
    }

    /// The meetings folder with the standard business/ and personal/.
    public static func mac(root: @escaping @Sendable () async -> URL?) -> MeetingLocator {
        mac(layout: { await root().map(MeetingsLayout.standard) })
    }

    /// key = MacMeetingsLocation.key(for:); folder = MacMeetingsLocation.folder(key:in:).
    public static func mac(layout: @escaping @Sendable () async -> MeetingsLayout?) -> MeetingLocator {
        MeetingLocator(layout: layout, key: { MacMeetingsLocation.key(for: $0) },
                       folder: { key, layout in MacMeetingsLocation.folder(key: key, in: layout) })
    }
}
