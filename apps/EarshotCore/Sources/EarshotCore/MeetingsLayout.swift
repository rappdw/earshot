import Foundation

/// A folder the user chose for a context, as resolved now.
public struct ChosenFolder: Sendable, Equatable {
    /// 12 lowercase hex characters, unique in the stored list.
    public let id: String
    /// The resolved folder; nil when it cannot be reached.
    public let url: URL?
    /// What Settings and notices show: "~/Work/Meetings" style.
    /// Never logged.
    public let displayPath: String

    public init(id: String, url: URL?, displayPath: String) {
        self.id = id
        self.url = url
        self.displayPath = displayPath
    }
}

public enum ContextFolderPlace: Sendable, Equatable {
    /// <meetings folder>/<context.rawValue>
    case standard
    case chosen(ChosenFolder)
}

public struct ContextFolders: Sendable, Equatable {
    public let context: MeetingContext
    public let current: ContextFolderPlace
    /// Chosen folders only, in stored order. The standard folder is an
    /// earlier folder implicitly whenever `current` is chosen.
    public let earlier: [ChosenFolder]

    public init(context: MeetingContext, current: ContextFolderPlace = .standard, earlier: [ChosenFolder] = []) {
        self.context = context
        self.current = current
        self.earlier = earlier
    }
}

public enum MeetingsTarget: Sendable, Equatable {
    /// Where new meetings of a destination go. `create`: true only for the
    /// standard context folders, which are made when missing.
    case folder(URL, locationKey: String?, create: Bool)
    /// The context's current folder is chosen and cannot be reached.
    case unavailable(MeetingContext)
}

/// Where meetings are, resolved: the meetings folder, the standard
/// business/ and personal/ folders inside it (always), and for each context
/// the folder the user chose and the ones it had before.
public struct MeetingsLayout: Sendable, Equatable {
    public let meetingsFolder: URL
    /// One per MeetingContext.allCases, in that order (missing ones are filled
    /// with .standard and no earlier folders; duplicates keep the first).
    public let contexts: [ContextFolders]

    public init(meetingsFolder: URL, contexts: [ContextFolders] = []) {
        self.meetingsFolder = meetingsFolder
        self.contexts = MeetingContext.allCases.map { context in
            contexts.first { $0.context == context } ?? ContextFolders(context: context)
        }
    }

    public static func standard(_ meetingsFolder: URL) -> MeetingsLayout {
        MeetingsLayout(meetingsFolder: meetingsFolder)
    }

    /// Every context .standard with no earlier folders.
    public var isStandard: Bool {
        contexts.allSatisfy { $0.current == .standard && $0.earlier.isEmpty }
    }

    public func folders(of context: MeetingContext) -> ContextFolders {
        contexts.first { $0.context == context } ?? ContextFolders(context: context)
    }

    /// <meetingsFolder>/<context.rawValue>
    public func standardFolder(of context: MeetingContext) -> URL {
        meetingsFolder.appendingPathComponent(context.rawValue, isDirectory: true)
    }

    // MARK: Locations

    /// Scan order: the meetings folder (isRoot), business/, personal/, then per
    /// context in allCases order its chosen current folder and its chosen
    /// earlier folders, each only when reachable.
    public var locations: [LibraryLocation] {
        var out = [LibraryLocation(url: meetingsFolder, context: nil, isRoot: true)]
        for context in MeetingContext.allCases {
            out.append(LibraryLocation(url: standardFolder(of: context), context: context, isRoot: false))
        }
        for folders in contexts {
            if case .chosen(let chosen) = folders.current, let location = Self.location(chosen, folders.context) {
                out.append(location)
            }
            for chosen in folders.earlier {
                if let location = Self.location(chosen, folders.context) { out.append(location) }
            }
        }
        return out
    }

    private static func location(_ chosen: ChosenFolder, _ context: MeetingContext) -> LibraryLocation? {
        guard let url = chosen.url else { return nil }
        return LibraryLocation(url: url, context: context, isRoot: false,
                               locationKey: MacMeetingsLocation.locationKey(context: context, chosenID: chosen.id))
    }

    /// The location with this key (nil is the meetings folder itself); nil
    /// when the key names no reachable location of this layout.
    public func location(forKey locationKey: String?) -> LibraryLocation? {
        locations.first { $0.locationKey == locationKey }
    }

    // MARK: Targets

    /// Where new meetings of `destination` go now.
    public func target(for destination: RecordingDestination) -> MeetingsTarget {
        guard let context = destination.context else {
            return .folder(meetingsFolder, locationKey: nil, create: false)
        }
        switch folders(of: context).current {
        case .standard:
            return .folder(standardFolder(of: context), locationKey: context.rawValue, create: true)
        case .chosen(let chosen):
            guard let url = chosen.url else { return .unavailable(context) }
            return .folder(url, locationKey: MacMeetingsLocation.locationKey(context: context, chosenID: chosen.id),
                           create: false)
        }
    }

    /// The location key of `destination`'s current folder (nil for the
    /// meetings folder). A chosen folder has its key whether or not it can be
    /// reached.
    public func currentLocationKey(for destination: RecordingDestination) -> String? {
        guard let context = destination.context else { return nil }
        switch folders(of: context).current {
        case .standard: return context.rawValue
        case .chosen(let chosen): return MacMeetingsLocation.locationKey(context: context, chosenID: chosen.id)
        }
    }

    /// Earlier folders of `context` that can be reached, the standard one
    /// first when current is chosen.
    public func earlierLocations(of context: MeetingContext) -> [LibraryLocation] {
        let folders = folders(of: context)
        var out: [LibraryLocation] = []
        if case .chosen = folders.current {
            out.append(LibraryLocation(url: standardFolder(of: context), context: context, isRoot: false))
        }
        for chosen in folders.earlier {
            if let location = Self.location(chosen, context) { out.append(location) }
        }
        return out
    }

    /// Chosen earlier ids that were reachable and listed in `scan` with no
    /// meetings. Never a current folder, never a standard folder, never one
    /// that was not listed.
    public func emptyEarlierIDs(in scan: LibraryScan) -> Set<String> {
        var out = Set<String>()
        for folders in contexts {
            for chosen in folders.earlier where chosen.url != nil {
                let key = MacMeetingsLocation.locationKey(context: folders.context, chosenID: chosen.id)
                if scan.listedCounts[key] == 0 { out.insert(chosen.id) }
            }
        }
        return out
    }

    /// Every chosen folder (current or earlier) whose url is nil.
    public func unreachableFolders() -> [(context: MeetingContext, folder: ChosenFolder, isCurrent: Bool)] {
        var out: [(context: MeetingContext, folder: ChosenFolder, isCurrent: Bool)] = []
        for folders in contexts {
            if case .chosen(let chosen) = folders.current, chosen.url == nil {
                out.append((folders.context, chosen, true))
            }
            for chosen in folders.earlier where chosen.url == nil {
                out.append((folders.context, chosen, false))
            }
        }
        return out
    }

    /// A copy with the meetings folder and every chosen url passed through
    /// `transform` (the app passes realpath for the watcher). Standard
    /// folders follow the transformed meetings folder.
    public func mappingFolders(_ transform: (URL) -> URL) -> MeetingsLayout {
        func mapped(_ chosen: ChosenFolder) -> ChosenFolder {
            ChosenFolder(id: chosen.id, url: chosen.url.map(transform), displayPath: chosen.displayPath)
        }
        let contexts = contexts.map { folders -> ContextFolders in
            let current: ContextFolderPlace
            switch folders.current {
            case .standard: current = .standard
            case .chosen(let chosen): current = .chosen(mapped(chosen))
            }
            return ContextFolders(context: folders.context, current: current, earlier: folders.earlier.map(mapped))
        }
        return MeetingsLayout(meetingsFolder: transform(meetingsFolder), contexts: contexts)
    }

    /// Nil, or the start refusal for a recording to `destination`.
    public func recordingRefusal(for destination: RecordingDestination) -> MacRecordingStartError? {
        if case .unavailable(let context) = target(for: destination) {
            return .contextFolderUnavailable(context)
        }
        return nil
    }
}
