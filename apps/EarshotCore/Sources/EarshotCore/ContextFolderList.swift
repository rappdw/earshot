import Foundation

/// One folder of the stored list: a security-scoped bookmark the Mac app made
/// when the user chose it, with the id that names it in meeting keys.
public struct StoredContextFolder: Sendable, Equatable {
    /// 12 lowercase hex characters, unique in the list.
    public let id: String
    public let bookmark: Data
    /// Display text only ("~/Work/Meetings"), kept so an unreachable folder can
    /// be named without resolving anything. Never logged.
    public let path: String

    public init(id: String, bookmark: Data, path: String) {
        self.id = id
        self.bookmark = bookmark
        self.path = path
    }
}

/// The preference `earshot.context-folders` (PreferenceKey.contextFolders): for
/// each context its current chosen folder and the chosen folders it had before.
/// Only the Mac app writes it, and only when the user chooses, removes or an
/// earlier folder is dropped, or a bookmark went stale. With no stored list
/// every context uses its standard folder in the meetings folder.
///
/// Reading is lenient and writing is stable: entries this version does not
/// know (a later version's named contexts) are kept and written back as they
/// were.
public struct ContextFolderList: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        /// "business" or "personal".
        public let name: String
        /// nil: the standard folder.
        public let current: StoredContextFolder?
        public let earlier: [StoredContextFolder]

        public init(name: String, current: StoredContextFolder? = nil, earlier: [StoredContextFolder] = []) {
            self.name = name
            self.current = current
            self.earlier = earlier
        }
    }

    public static let schema = 1

    /// Known contexts' entries, in stored order.
    public let entries: [Entry]
    private let unknown: [JSONValue]

    public static let empty = ContextFolderList(entries: [], unknown: [])

    public init(entries: [Entry]) {
        self.init(entries: entries, unknown: [])
    }

    private init(entries: [Entry], unknown: [JSONValue]) {
        self.entries = entries
        self.unknown = unknown
    }

    // MARK: Reading

    /// Lenient: nil, unparseable JSON, a schema other than 1, or no "contexts"
    /// array gives .empty. Per entry: a non-object, or a name that is not a
    /// MeetingContext, is kept verbatim and otherwise ignored; a folder with a
    /// bad id (not 12 lowercase hex characters), empty or bad base64, or a
    /// non-string path is dropped; an id seen twice keeps the first; a known
    /// name seen twice keeps the first.
    public static func decode(_ data: Data?) -> ContextFolderList {
        guard let data, let root = try? JSONText.parse(data), let object = root.objectValue,
              object["schema"]?.numberValue?.intValue == schema,
              let items = object["contexts"]?.arrayValue else { return .empty }
        var entries: [Entry] = []
        var unknown: [JSONValue] = []
        var seenIDs = Set<String>()
        func folder(_ value: JSONValue?) -> StoredContextFolder? {
            guard let object = value?.objectValue,
                  let id = object["id"]?.stringValue, MacMeetingsLocation.isChosenID(id),
                  let text = object["bookmark"]?.stringValue, let bookmark = Data(base64Encoded: text),
                  !bookmark.isEmpty, let path = object["path"]?.stringValue else { return nil }
            guard seenIDs.insert(id).inserted else { return nil }
            return StoredContextFolder(id: id, bookmark: bookmark, path: path)
        }
        for item in items {
            guard let object = item.objectValue, let name = object["name"]?.stringValue,
                  MeetingContext(rawValue: name) != nil else {
                unknown.append(item)
                continue
            }
            guard !entries.contains(where: { $0.name == name }) else { continue }
            let current = folder(object["current"])
            let earlier = (object["earlier"]?.arrayValue ?? []).compactMap { folder($0) }
            entries.append(Entry(name: name, current: current, earlier: earlier))
        }
        return ContextFolderList(entries: entries, unknown: unknown)
    }

    // MARK: Writing

    /// Sorted keys, compact, schema 1: known entries in MeetingContext.allCases
    /// order, then the unknown entries as they were read.
    public func encoded() -> Data {
        func folderValue(_ folder: StoredContextFolder) -> JSONValue {
            .object(JSONObject([("bookmark", .string(folder.bookmark.base64EncodedString())),
                                ("id", .string(folder.id)), ("path", .string(folder.path))]))
        }
        var items: [JSONValue] = []
        for context in MeetingContext.allCases {
            guard let entry = entries.first(where: { $0.name == context.rawValue }) else { continue }
            var pairs: [(String, JSONValue)] = []
            if let current = entry.current { pairs.append(("current", folderValue(current))) }
            pairs.append(("earlier", .array(entry.earlier.map(folderValue))))
            pairs.append(("name", .string(entry.name)))
            items.append(.object(JSONObject(pairs)))
        }
        items.append(contentsOf: unknown)
        let root = JSONValue.object(JSONObject([("contexts", .array(items)), ("schema", .int(Self.schema))]))
        var out = ""
        Self.write(root, to: &out)
        return Data(out.utf8)
    }

    private static func write(_ value: JSONValue, to out: inout String) {
        switch value {
        case .null: out += "null"
        case .bool(let flag): out += flag ? "true" : "false"
        case .number(let number): out += number.text
        case .string(let text): writeString(text, to: &out)
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                write(item, to: &out)
            }
            out += "]"
        case .object(let object):
            out += "{"
            for (index, entry) in object.entries.enumerated() {
                if index > 0 { out += "," }
                writeString(entry.key, to: &out)
                out += ":"
                write(entry.value, to: &out)
            }
            out += "}"
        }
    }

    private static func writeString(_ text: String, to out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }

    // MARK: Reading the list

    /// The entry of `context`; an empty one when absent.
    public func entry(for context: MeetingContext) -> Entry {
        entries.first { $0.name == context.rawValue } ?? Entry(name: context.rawValue)
    }

    /// Every id in the list, current and earlier.
    public var allIDs: Set<String> {
        var ids = Set<String>()
        for entry in entries {
            if let current = entry.current { ids.insert(current.id) }
            for folder in entry.earlier { ids.insert(folder.id) }
        }
        return ids
    }

    // MARK: Operations. Each returns a new list; none touches a file.

    private func replacing(_ entry: Entry) -> ContextFolderList {
        var next = entries
        if let index = next.firstIndex(where: { $0.name == entry.name }) {
            next[index] = entry
        } else {
            next.append(entry)
        }
        return ContextFolderList(entries: next, unknown: unknown)
    }

    /// `folder` becomes current. A chosen current folder the context had goes
    /// to its earlier folders; the standard folder is earlier implicitly. An
    /// earlier entry with the same id is removed first.
    public func choosing(_ folder: StoredContextFolder, for context: MeetingContext) -> ContextFolderList {
        let old = entry(for: context)
        var earlier = old.earlier.filter { $0.id != folder.id }
        if let current = old.current, current.id != folder.id { earlier.append(current) }
        return replacing(Entry(name: old.name, current: folder, earlier: earlier))
    }

    /// The earlier folder with this id becomes current, keeping its id, so its
    /// meetings keep their keys. The old chosen current goes to earlier. Unchanged
    /// when the context has no such earlier folder.
    public func reselecting(earlierID: String, for context: MeetingContext) -> ContextFolderList {
        let old = entry(for: context)
        guard let chosen = old.earlier.first(where: { $0.id == earlierID }) else { return self }
        var earlier = old.earlier.filter { $0.id != earlierID }
        if let current = old.current { earlier.append(current) }
        return replacing(Entry(name: old.name, current: chosen, earlier: earlier))
    }

    /// The context goes back to its standard folder. The old chosen current goes to earlier.
    public func settingStandard(for context: MeetingContext) -> ContextFolderList {
        let old = entry(for: context)
        var earlier = old.earlier
        if let current = old.current { earlier.append(current) }
        return replacing(Entry(name: old.name, current: nil, earlier: earlier))
    }

    /// Forgets an earlier folder. A current folder with that id is kept.
    public func removing(earlierID: String) -> ContextFolderList {
        pruning(emptyEarlierIDs: [earlierID])
    }

    /// Forgets these earlier folders. A current folder is never dropped.
    public func pruning(emptyEarlierIDs ids: Set<String>) -> ContextFolderList {
        let next = entries.map { entry in
            Entry(name: entry.name, current: entry.current, earlier: entry.earlier.filter { !ids.contains($0.id) })
        }
        return ContextFolderList(entries: next, unknown: unknown)
    }

    /// A fresh bookmark and display path for the current or earlier folder with `id`.
    public func replacingBookmark(id: String, bookmark: Data, path: String) -> ContextFolderList {
        func swap(_ folder: StoredContextFolder) -> StoredContextFolder {
            folder.id == id ? StoredContextFolder(id: id, bookmark: bookmark, path: path) : folder
        }
        let next = entries.map { entry in
            Entry(name: entry.name, current: entry.current.map(swap), earlier: entry.earlier.map(swap))
        }
        return ContextFolderList(entries: next, unknown: unknown)
    }

    /// 12 lowercase hex characters that are not in `allIDs`, from `random`
    /// (default: a UUID's text). The text is lowercased, its dashes removed
    /// and its first 12 characters taken; one that is not hex or is taken is
    /// skipped, and after 64 tries a UUID is used.
    public func newID(random: () -> String = { UUID().uuidString }) -> String {
        func shape(_ text: String) -> String {
            String(text.lowercased().filter { $0 != "-" }.prefix(12))
        }
        let taken = allIDs
        for _ in 0..<64 {
            let candidate = shape(random())
            if MacMeetingsLocation.isChosenID(candidate), !taken.contains(candidate) { return candidate }
        }
        while true {
            let candidate = shape(UUID().uuidString)
            if !taken.contains(candidate) { return candidate }
        }
    }

    // MARK: Layout

    /// The layout over `meetingsFolder`. `resolved[id]` is the reachable URL of
    /// a chosen folder; an id that is absent is unreachable.
    public func layout(meetingsFolder: URL, resolved: [String: URL]) -> MeetingsLayout {
        func chosen(_ folder: StoredContextFolder) -> ChosenFolder {
            ChosenFolder(id: folder.id, url: resolved[folder.id], displayPath: folder.path)
        }
        let contexts = MeetingContext.allCases.map { context -> ContextFolders in
            let entry = entry(for: context)
            return ContextFolders(context: context, current: entry.current.map { .chosen(chosen($0)) } ?? .standard,
                                  earlier: entry.earlier.map(chosen))
        }
        return MeetingsLayout(meetingsFolder: meetingsFolder, contexts: contexts)
    }
}
