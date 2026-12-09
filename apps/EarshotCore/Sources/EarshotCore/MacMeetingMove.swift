import Foundation

/// Why a move was refused or failed, on the Mac (DESIGN 4.15).
public enum MacMeetingMoveError: Error, Sendable, Equatable, CaseIterable {
    case notFound, alreadyThere, stillRecording, beingDelivered, reservedName,
         nameTaken, beingTranscribed, beingSummarized, otherVolume, couldNotMove,
         beingImported, beingChanged, destinationUnavailable

    public var message: String {
        switch self {
        case .notFound: return "This meeting is no longer in the meetings folder."
        case .alreadyThere: return "This meeting is already there."
        case .stillRecording: return "This meeting is still being recorded. Try again when the recording has stopped."
        case .beingDelivered:
            return "\(AppName.display) is still moving this recording into the meetings folder. Try again in a moment."
        case .reservedName:
            return "A meeting folder named business or personal cannot go directly in the meetings folder."
        case .nameTaken: return "A folder with the same name is already there. Neither folder was changed."
        case .beingTranscribed: return "This meeting is being transcribed. Try again when it is finished."
        case .beingSummarized: return "This meeting is being summarized. Try again when it is finished."
        case .otherVolume:
            return "That folder is on another disk, so \(AppName.display) cannot move the meeting there safely. Nothing was changed."
        case .couldNotMove: return "\(AppName.display) could not move the meeting. Nothing was changed."
        case .beingImported: return "\(AppName.display) is importing a meeting. Try again when the import is finished."
        case .beingChanged: return "This meeting is being changed. Try again in a moment."
        case .destinationUnavailable:
            return "The folder for that context cannot be found. Reconnect its disk, or choose the folder again in \(AppName.display)'s Settings. Nothing was changed."
        }
    }
}

public struct MacMeetingMoved: Sendable, Equatable {
    public let oldKey: String
    public let newKey: String
    /// false only when meeting.json was written, the write failed, and the
    /// folder could not be renamed back (the meeting is moved; its context
    /// field is stale). Missing or unreadable meeting.json: true (nothing to write).
    public let recordUpdated: Bool

    public init(oldKey: String, newKey: String, recordUpdated: Bool) {
        self.oldKey = oldKey
        self.newKey = newKey
        self.recordUpdated = recordUpdated
    }
}

public struct MacMeetingMoveRefusal: Sendable, Equatable {
    public let key: String
    /// entry.title, else the folder name, else the key. User text.
    public let title: String
    public let error: MacMeetingMoveError

    public init(key: String, title: String, error: MacMeetingMoveError) {
        self.key = key
        self.title = title
        self.error = error
    }
}

public struct MacMeetingMoveReport: Sendable, Equatable {
    public let destination: RecordingDestination
    /// In the order asked. Meetings already in the destination are in `unchanged`, not here.
    public let moved: [MacMeetingMoved]
    public let unchanged: [String]
    public let refused: [MacMeetingMoveRefusal]
    /// Old key to title, for the moved meetings.
    public let movedTitles: [String: String]

    public init(destination: RecordingDestination, moved: [MacMeetingMoved] = [], unchanged: [String] = [],
                refused: [MacMeetingMoveRefusal] = [], movedTitles: [String: String] = [:]) {
        self.destination = destination
        self.moved = moved
        self.unchanged = unchanged
        self.refused = refused
        self.movedTitles = movedTitles
    }

    /// The number asked for (moved + unchanged + refused).
    public var total: Int { moved.count + unchanged.count + refused.count }

    private static func line(_ title: String, _ text: String) -> String {
        "\u{201C}\(title)\u{201D}: \(text)"
    }

    /// nil when nothing was refused and every record was updated. One key asked:
    /// the refusal's message alone. Several: "Moved M of N meetings to <title>."
    /// then one line per refusal, then one per moved meeting whose record is stale.
    public var message: String? {
        let stale = moved.filter { !$0.recordUpdated }
        if refused.isEmpty && stale.isEmpty { return nil }
        if total == 1, let only = refused.first { return only.error.message }
        var lines: [String] = []
        if total > 1 {
            lines.append("Moved \(moved.count + unchanged.count) of \(total) meetings to "
                         + "\(MeetingMoveMenu.title(for: destination)).")
        }
        for refusal in refused { lines.append(Self.line(refusal.title, refusal.error.message)) }
        for item in stale {
            let title = movedTitles[item.oldKey] ?? item.oldKey
            lines.append(Self.line(title, "moved, but its meeting.json still names the old context."))
        }
        return lines.joined(separator: "\n")
    }

    /// `keys` with each moved oldKey replaced by its newKey; other keys kept.
    public func followingSelection(_ keys: Set<String>) -> Set<String> {
        var out = keys
        for item in moved where out.remove(item.oldKey) != nil { out.insert(item.newKey) }
        return out
    }
}

/// Moves Mac meetings between the meetings folder and each context's current
/// folder (business/ and personal/, or the folder the user chose for it)
/// with one rename(2) each, then sets meeting.json's context. Holds every
/// refusal and the order of operations (DESIGN 4.15). Never copies and never
/// deletes: FileManager's move is not used because it copies across volumes.
public struct MacMeetingMover: Sendable {
    private let layout: MeetingsLayout
    private let staging: MacRecordingStaging
    private let timeZone: TimeZone
    private let clock: any Clock
    private let transcriber: MacTranscriber
    private let summarizer: PhoneSummarizer
    private let renameItem: @Sendable (String, String) -> Int32
    private let writeRecord: @Sendable (MeetingFolder, MeetingRecord) throws -> Void

    /// `renameItem` and `writeRecord` are seams for tests. renameItem returns 0,
    /// or -1 with errno set, like rename(2).
    public init(layout: MeetingsLayout, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer,
                renameItem: @escaping @Sendable (String, String) -> Int32 = { rename($0, $1) },
                writeRecord: @escaping @Sendable (MeetingFolder, MeetingRecord) throws -> Void = {
                    try $0.writeRecord($1)
                }) {
        self.layout = layout
        self.staging = staging
        self.timeZone = timeZone
        self.clock = clock
        self.transcriber = transcriber
        self.summarizer = summarizer
        self.renameItem = renameItem
        self.writeRecord = writeRecord
    }

    /// The meetings folder with the standard business/ and personal/.
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer,
                renameItem: @escaping @Sendable (String, String) -> Int32 = { rename($0, $1) },
                writeRecord: @escaping @Sendable (MeetingFolder, MeetingRecord) throws -> Void = {
                    try $0.writeRecord($1)
                }) {
        self.init(layout: .standard(root), staging: staging, timeZone: timeZone, clock: clock,
                  transcriber: transcriber, summarizer: summarizer, renameItem: renameItem,
                  writeRecord: writeRecord)
    }

    /// The destination's current folder, nil when it is a chosen one that cannot be reached.
    private func parent(of destination: RecordingDestination) -> URL? {
        if case .folder(let url, _, _) = layout.target(for: destination) { return url }
        return nil
    }

    /// destinationUnavailable when the destination's current folder is a
    /// chosen one that cannot be reached; nil otherwise. The model asks this
    /// first, for the whole move.
    public func destinationRefusal(_ destination: RecordingDestination) -> MacMeetingMoveError? {
        if case .unavailable = layout.target(for: destination) { return .destinationUnavailable }
        return nil
    }

    private func entry(of folder: MeetingFolder, parsed: MacMeetingKey) -> LibraryEntry? {
        MeetingLibrary(layout: layout, timeZone: timeZone)
            .entry(for: folder.url, context: parsed.context, locationKey: parsed.locationKey).0
    }

    private func exists(atPath path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// The title a message shows: entry.title, else the folder name, else the key.
    private func title(for key: String) -> String {
        guard let parsed = MacMeetingsLocation.parseKey(key) else { return key }
        if let folder = MacMeetingsLocation.folder(key: key, in: layout),
           let title = entry(of: folder, parsed: parsed)?.title, !title.isEmpty {
            return title
        }
        return parsed.name
    }

    /// Refusals that read only the disk, in DESIGN 4.15's order up to nameTaken:
    /// notFound, destinationUnavailable, alreadyThere, stillRecording,
    /// beingDelivered, reservedName, nameTaken. alreadyThere means the meeting is
    /// in the destination's current folder: one in an earlier folder of the same
    /// context is not.
    public func refusal(key: String, to destination: RecordingDestination) -> MacMeetingMoveError? {
        guard let parsed = MacMeetingsLocation.parseKey(key),
              let folder = MacMeetingsLocation.folder(key: key, in: layout) else { return .notFound }
        if let unavailable = destinationRefusal(destination) { return unavailable }
        if parsed.locationKey == layout.currentLocationKey(for: destination) { return .alreadyThere }
        if RecordingFinisher.isUnfinished(folder) { return .stillRecording }
        if let found = entry(of: folder, parsed: parsed),
           LibraryPending.isStillRecording(found, now: clock.now(), recording: []) {
            return .stillRecording
        }
        if RecordingDelivery.isDelivering(folderName: parsed.name, locationKey: parsed.locationKey,
                                          staging: staging) {
            return .beingDelivered
        }
        if destination == .meetingsFolder, MeetingContext(rawValue: parsed.name) != nil { return .reservedName }
        guard let destinationParent = parent(of: destination) else { return .destinationUnavailable }
        let target = destinationParent.appendingPathComponent(parsed.name, isDirectory: true)
        if exists(atPath: target.path) { return .nameTaken }
        return nil
    }

    /// One meeting. Throws MacMeetingMoveError. Returns the old and new key.
    public func move(key: String, to destination: RecordingDestination) async throws -> MacMeetingMoved {
        if let refusal = refusal(key: key, to: destination) { throw refusal }
        guard let parsed = MacMeetingsLocation.parseKey(key) else { throw MacMeetingMoveError.notFound }
        let newKey = MacMeetingsLocation.key(folderName: parsed.name,
                                             locationKey: layout.currentLocationKey(for: destination))

        guard await transcriber.reserveForDeletion(id: key) else { throw MacMeetingMoveError.beingTranscribed }
        guard await transcriber.reserveForDeletion(id: newKey) else {
            await transcriber.endReservation(id: key)
            throw MacMeetingMoveError.beingTranscribed
        }
        guard await summarizer.reserve(folderName: key) else {
            await endAll(old: key, new: newKey, summarizerKeys: [])
            throw MacMeetingMoveError.beingSummarized
        }
        guard await summarizer.reserve(folderName: newKey) else {
            await endAll(old: key, new: newKey, summarizerKeys: [key])
            throw MacMeetingMoveError.beingSummarized
        }

        let moved: MacMeetingMoved
        do {
            moved = try await perform(key: key, newKey: newKey, name: parsed.name, destination: destination)
        } catch {
            await endAll(old: key, new: newKey, summarizerKeys: [key, newKey])
            throw error
        }
        await endAll(old: key, new: newKey, summarizerKeys: [key, newKey])
        return moved
    }

    private func endAll(old: String, new: String, summarizerKeys: [String]) async {
        await transcriber.endReservation(id: old)
        await transcriber.endReservation(id: new)
        for key in summarizerKeys { await summarizer.endReservation(folderName: key) }
    }

    /// Steps 6 to 10 of the order of operations, with every reservation held.
    private func perform(key: String, newKey: String, name: String,
                         destination: RecordingDestination) async throws -> MacMeetingMoved {
        guard let parsedOld = MacMeetingsLocation.parseKey(key),
              let sourceLocation = layout.location(forKey: parsedOld.locationKey) else {
            throw MacMeetingMoveError.notFound
        }
        guard case .folder(let destinationParent, _, let create) = layout.target(for: destination) else {
            throw MacMeetingMoveError.destinationUnavailable
        }
        let source = sourceLocation.url.appendingPathComponent(name, isDirectory: true)
        let target = destinationParent.appendingPathComponent(name, isDirectory: true)

        if create {
            try ensureDirectory(destinationParent)
        } else {
            // A folder the user chose is never made: missing means unplugged or deleted.
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: destinationParent.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { throw MacMeetingMoveError.destinationUnavailable }
        }
        if exists(atPath: target.path) { throw MacMeetingMoveError.nameTaken }

        // rename(2) onto an existing directory replaces it only when it is
        // empty, so the only thing this call could destroy is an empty
        // directory created since the check above. Accepted.
        if renameItem(source.path, target.path) != 0 {
            switch errno {
            case EXDEV: throw MacMeetingMoveError.otherVolume
            case EEXIST, ENOTEMPTY, ENOTDIR: throw MacMeetingMoveError.nameTaken
            case ENOENT: throw MacMeetingMoveError.notFound
            default: throw MacMeetingMoveError.couldNotMove
            }
        }

        var recordUpdated = true
        let folder = MeetingFolder(url: target)
        if let original = (try? folder.readRecord()) ?? nil {
            var changed = original
            changed.setContext(destination.context)
            if changed != original {
                do {
                    try writeRecord(folder, changed)
                } catch {
                    if renameItem(target.path, source.path) == 0 { throw MacMeetingMoveError.couldNotMove }
                    recordUpdated = false
                }
            }
        }

        await transcriber.moved(from: key, to: newKey)
        await summarizer.moved(from: key, to: newKey)
        return MacMeetingMoved(oldKey: key, newKey: newKey, recordUpdated: recordUpdated)
    }

    private func ensureDirectory(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } catch {
            var nowDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &nowDirectory), nowDirectory.boolValue {
                return
            }
            throw MacMeetingMoveError.couldNotMove
        }
    }

    /// Several, one at a time in the given order; never throws. alreadyThere goes to `unchanged`.
    /// A key given twice is handled once (first position).
    public func move(keys: [String], to destination: RecordingDestination) async -> MacMeetingMoveReport {
        var seen = Set<String>()
        var moved: [MacMeetingMoved] = []
        var unchanged: [String] = []
        var refused: [MacMeetingMoveRefusal] = []
        var titles: [String: String] = [:]
        for key in keys where seen.insert(key).inserted {
            let label = title(for: key)
            do {
                moved.append(try await move(key: key, to: destination))
                titles[key] = label
            } catch MacMeetingMoveError.alreadyThere {
                unchanged.append(key)
            } catch let error as MacMeetingMoveError {
                refused.append(MacMeetingMoveRefusal(key: key, title: label, error: error))
            } catch {
                refused.append(MacMeetingMoveRefusal(key: key, title: label, error: .couldNotMove))
            }
        }
        return MacMeetingMoveReport(destination: destination, moved: moved, unchanged: unchanged,
                                    refused: refused, movedTitles: titles)
    }
}

/// One entry of the Move to submenu.
public struct MeetingMoveChoice: Sendable, Equatable, Identifiable {
    public let destination: RecordingDestination
    public let title: String
    public let isEnabled: Bool

    public init(destination: RecordingDestination, title: String, isEnabled: Bool) {
        self.destination = destination
        self.title = title
        self.isEnabled = isEnabled
    }

    /// destination.stagingFolderName: "business", "personal", "root".
    public var id: String { destination.stagingFolderName }
}

public enum MeetingMoveMenu {
    /// "Move to"
    public static let title = "Move to"

    /// "Business", "Personal", "Other".
    public static func title(for destination: RecordingDestination) -> String {
        switch destination {
        case .meetingsFolder: return MacLibrarySection.other.title
        case .context(let context): return context.title
        }
    }

    /// RecordingDestination.allCases order. A choice is disabled when every
    /// parseable key is already in it; with no parseable key every choice is disabled.
    public static func choices(forKeys keys: [String]) -> [MeetingMoveChoice] {
        let contexts = keys.compactMap { MacMeetingsLocation.parse($0) }.map(\.context)
        return RecordingDestination.allCases.map { destination in
            let allThere = contexts.isEmpty || contexts.allSatisfy { $0 == destination.context }
            return MeetingMoveChoice(destination: destination, title: title(for: destination), isEnabled: !allThere)
        }
    }

    /// The same by location: a choice is disabled when every parseable key is
    /// in that destination's current folder. A meeting in an earlier folder of
    /// a context can still be moved to that context.
    public static func choices(forKeys keys: [String], layout: MeetingsLayout) -> [MeetingMoveChoice] {
        let locations = keys.compactMap { MacMeetingsLocation.parseKey($0) }.map(\.locationKey)
        return RecordingDestination.allCases.map { destination in
            let current = layout.currentLocationKey(for: destination)
            let allThere = locations.isEmpty || locations.allSatisfy { $0 == current }
            return MeetingMoveChoice(destination: destination, title: title(for: destination), isEnabled: !allThere)
        }
    }

    /// "2 meetings selected." (count >= 2; the detail pane's text).
    public static func selectionText(count: Int) -> String { "\(count) meetings selected." }
}
