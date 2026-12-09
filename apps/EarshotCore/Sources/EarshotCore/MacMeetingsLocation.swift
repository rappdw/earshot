import Foundation

/// A parsed meeting key.
public struct MacMeetingKey: Sendable, Equatable {
    /// nil, "business", "personal", "business@<id>" or "personal@<id>".
    public let locationKey: String?
    /// The context of the location; nil for the meetings folder itself.
    public let context: MeetingContext?
    public let name: String

    public init(locationKey: String?, context: MeetingContext?, name: String) {
        self.locationKey = locationKey
        self.context = context
        self.name = name
    }
}

/// How the Mac names a meeting: "<location key>/<folder>" or "<folder>" for
/// the meetings folder itself. On the standard folders that is "business/<folder>"
/// and "personal/<folder>", the same key MacTranscriptionItem uses; in a folder
/// the user chose it is "business@<id>/<folder>". A key that comes back from the
/// screen is parsed and checked here before any file is touched.
public enum MacMeetingsLocation {
    public static func key(for entry: LibraryEntry) -> String {
        key(folderName: entry.folder.name, locationKey: entry.locationKey)
    }

    public static func key(folderName: String, context: MeetingContext?) -> String {
        key(folderName: folderName, locationKey: context?.rawValue)
    }

    public static func key(folderName: String, locationKey: String?) -> String {
        guard let locationKey else { return folderName }
        return locationKey + "/" + folderName
    }

    /// "business@<id>"
    public static func locationKey(context: MeetingContext, chosenID: String) -> String {
        context.rawValue + "@" + chosenID
    }

    /// 12 lowercase hex characters.
    public static func isChosenID(_ id: String) -> Bool {
        let scalars = Array(id.unicodeScalars)
        return scalars.count == 12 && scalars.allSatisfy {
            ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
        }
    }

    /// The context of a location key that is one of the four forms, else nil.
    private static func context(ofLocationKey text: String) -> MeetingContext? {
        for candidate in MeetingContext.allCases {
            if text == candidate.rawValue { return candidate }
            let prefix = candidate.rawValue + "@"
            if text.unicodeScalars.starts(with: prefix.unicodeScalars) {
                let id = String(String.UnicodeScalarView(text.unicodeScalars.dropFirst(prefix.unicodeScalars.count)))
                if isChosenID(id) { return candidate }
            }
        }
        return nil
    }

    /// nil unless: an optional location key and "/" (business, personal,
    /// business@<id> or personal@<id>), then a name that is not empty, has no
    /// "/" and no NUL, does not start with ".", and (with no location key) is
    /// not "business" or "personal".
    public static func parseKey(_ key: String) -> MacMeetingKey? {
        let scalars = key.unicodeScalars
        if scalars.contains(where: { $0.value == 0 }) { return nil }
        let head: String?
        let name: String
        if let slash = scalars.firstIndex(of: "/") {
            head = String(String.UnicodeScalarView(scalars[..<slash]))
            name = String(String.UnicodeScalarView(scalars[scalars.index(after: slash)...]))
        } else {
            head = nil
            name = key
        }
        if name.isEmpty || name.hasPrefix(".") || name.unicodeScalars.contains(where: { $0 == "/" }) { return nil }
        guard let head else {
            if MeetingContext(rawValue: name) != nil { return nil }
            return MacMeetingKey(locationKey: nil, context: nil, name: name)
        }
        guard let context = context(ofLocationKey: head) else { return nil }
        return MacMeetingKey(locationKey: head, context: context, name: name)
    }

    /// parseKey as the pair older callers use.
    public static func parse(_ key: String) -> (context: MeetingContext?, name: String)? {
        parseKey(key).map { ($0.context, $0.name) }
    }

    /// The location of the key in `layout`, then the folder when it is an
    /// existing directory. A chosen id the layout does not have, or cannot
    /// reach, gives nil.
    public static func folder(key: String, in layout: MeetingsLayout) -> MeetingFolder? {
        guard let parsed = parseKey(key), let location = layout.location(forKey: parsed.locationKey) else {
            return nil
        }
        let url = location.url.appendingPathComponent(parsed.name, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return MeetingFolder(url: url)
    }

    /// root[/context]/name as a MeetingFolder when parse succeeds and it is an existing directory.
    public static func folder(key: String, in root: URL) -> MeetingFolder? {
        folder(key: key, in: .standard(root))
    }

    /// MeetingDeletion.sweepLeftovers in every reachable location of `layout`.
    public static func sweepDeletionLeftovers(in layout: MeetingsLayout) {
        for location in layout.locations {
            MeetingDeletion.sweepLeftovers(in: location.url)
        }
    }

    /// MeetingDeletion.sweepLeftovers in root, root/business and root/personal.
    public static func sweepDeletionLeftovers(in root: URL) {
        sweepDeletionLeftovers(in: .standard(root))
    }
}
