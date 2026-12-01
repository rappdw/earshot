import Foundation

public struct LibraryEventFlags: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let mustScanSubDirs = LibraryEventFlags(rawValue: 1 << 0)
    /// The system dropped events (user or kernel).
    public static let eventsDropped = LibraryEventFlags(rawValue: 1 << 1)
    public static let rootChanged = LibraryEventFlags(rawValue: 1 << 2)
}

public struct LibraryEvent: Sendable, Equatable {
    public let path: String
    public let flags: LibraryEventFlags

    public init(path: String, flags: LibraryEventFlags = []) {
        self.path = path
        self.flags = flags
    }
}

/// What a batch of file system events means for the library.
public struct LibraryChanges: Sendable, Equatable {
    /// Resolve the bookmark again and start a new stream.
    public var rootChanged: Bool
    /// Rescan and reload whichever meeting is open.
    public var everything: Bool
    /// Rescan.
    public var listChanged: Bool
    /// Keys whose folders changed.
    public var meetings: Set<String>

    public init(rootChanged: Bool = false, everything: Bool = false, listChanged: Bool = false,
                meetings: Set<String> = []) {
        self.rootChanged = rootChanged
        self.everything = everything
        self.listChanged = listChanged
        self.meetings = meetings
    }

    public static let none = LibraryChanges()

    public var isEmpty: Bool { self == .none }

    public func affects(key: String) -> Bool { everything || meetings.contains(key) }

    /// Per event, first rule wins; the results are merged.
    public static func from(_ events: [LibraryEvent], root: URL) -> LibraryChanges {
        let rootParts = root.standardizedFileURL.pathComponents
        var merged = LibraryChanges()
        for event in events {
            let one = classify(event, rootParts: rootParts)
            merged.rootChanged = merged.rootChanged || one.rootChanged
            merged.everything = merged.everything || one.everything
            merged.listChanged = merged.listChanged || one.listChanged
            merged.meetings.formUnion(one.meetings)
        }
        return merged
    }

    private static func classify(_ event: LibraryEvent, rootParts: [String]) -> LibraryChanges {
        if event.flags.contains(.rootChanged) { return LibraryChanges(rootChanged: true, everything: true) }
        if !event.flags.isDisjoint(with: [.mustScanSubDirs, .eventsDropped]) {
            return LibraryChanges(everything: true)
        }
        let parts = URL(fileURLWithPath: event.path).standardizedFileURL.pathComponents
        guard parts.count >= rootParts.count, Array(parts[..<rootParts.count]) == rootParts else {
            return LibraryChanges(everything: true)
        }
        let relative = Array(parts[rootParts.count...])
        guard let first = relative.first else { return LibraryChanges(listChanged: true) }
        if first.hasPrefix(".") { return .none }
        if MeetingContext(rawValue: first) != nil {
            guard relative.count > 1 else { return LibraryChanges(listChanged: true) }
            let second = relative[1]
            if second.hasPrefix(".") { return .none }
            return LibraryChanges(listChanged: true, meetings: [first + "/" + second])
        }
        return LibraryChanges(listChanged: true, meetings: [first])
    }
}
