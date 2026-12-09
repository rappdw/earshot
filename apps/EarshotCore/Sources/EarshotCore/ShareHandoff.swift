import Foundation

/// One share, as the extension left it in the App Group (DESIGN 4.18).
public struct ShareHandoff: Sendable, Equatable {
    public static let schema = 1
    /// A UUID string; also the file's name before ".json".
    public let id: String
    public let link: LinkAddress
    /// Whole seconds.
    public let sharedAt: Date
    /// As sent (ShareSetup.options); nil when none.
    public let initialPrompt: String?
    public let language: String?
    /// nil: a link waiting to be sent. Else the job earmark accepted.
    public var jobID: JobID?
    public var options: LinkOptions { LinkOptions(initialPrompt: initialPrompt, language: language) }

    public init(id: String, link: LinkAddress, sharedAt: Date, initialPrompt: String?, language: String?,
                jobID: JobID? = nil) {
        self.id = id
        self.link = link
        self.sharedAt = LinkEntry.wholeSeconds(sharedAt)
        self.initialPrompt = initialPrompt
        self.language = language
        self.jobID = jobID
    }

    private static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return formatter.string(from: date)
    }

    /// {"id","initial_prompt","job_id","language","schema":1,"shared_at","url"}: keys sorted, compact,
    /// "/" not escaped, nulls written, shared_at ISO 8601 UTC whole seconds (as the ledger's added_at).
    public func encoded() throws -> Data {
        let object: [String: Any] = [
            "id": id,
            "initial_prompt": initialPrompt.map { $0 as Any } ?? NSNull(),
            "job_id": jobID.map { $0.rawValue as Any } ?? NSNull(),
            "language": language.map { $0 as Any } ?? NSNull(),
            "schema": Self.schema,
            "shared_at": Self.format(sharedAt),
            "url": link.text,
        ]
        return try JSONSerialization.data(withJSONObject: object,
                                          options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// nil unless: a JSON object; schema 1; id a UUID string (LinkLedger's rule); url passes
    /// LinkAddress.check; shared_at parses; job_id null or a valid JobID; initial_prompt and language
    /// strings or null. Other keys are ignored.
    public static func decode(_ data: Data) -> ShareHandoff? {
        guard let parsed = try? JSONSerialization.jsonObject(with: data),
              let object = parsed as? [String: Any],
              let schema = object["schema"] as? Int, schema == Self.schema,
              let id = object["id"] as? String, LinkLedger.isUUID(id),
              let url = object["url"] as? String, case .success(let link) = LinkAddress.check(url),
              let sharedText = object["shared_at"] as? String, let shared = parseEarmarkDate(sharedText)
        else { return nil }
        var jobID: JobID?
        switch object["job_id"] {
        case nil, is NSNull: break
        case let text as String:
            guard let parsedID = JobID(text) else { return nil }
            jobID = parsedID
        default: return nil
        }
        var prompt: String?
        switch object["initial_prompt"] {
        case nil, is NSNull: break
        case let text as String: prompt = text
        default: return nil
        }
        var language: String?
        switch object["language"] {
        case nil, is NSNull: break
        case let text as String: language = text
        default: return nil
        }
        return ShareHandoff(id: id, link: link, sharedAt: shared, initialPrompt: prompt, language: language,
                            jobID: jobID)
    }
}

public enum ShareInboxError: Error, Sendable, Equatable {
    /// The Shares folder does not exist: the app has not been set up since it was installed.
    case missing
}

/// <group container>/Library/Application Support/Shares: one <id>.json per share.
public struct ShareInbox: Sendable {
    public static let maxFileBytes = 65_536
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// container/Library/Application Support/Shares
    public static func folder(inGroupContainer container: URL) -> URL {
        container.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Shares", isDirectory: true)
    }

    /// The folder exists and is a directory.
    public var exists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// App only. Creates the folder (with intermediate folders) if needed, then protect(folder).
    public func prepare(protect: (URL) throws -> Void) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try protect(folder)
    }

    private func file(for id: String) throws -> URL {
        // The id becomes a file name: only a UUID string is allowed.
        guard LinkLedger.isUUID(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        return folder.appendingPathComponent(id + ".json", isDirectory: false)
    }

    /// Extension. Throws .missing when the folder does not exist (never creates it). Then
    /// protect(folder), then AtomicFile.write(handoff.encoded(), to: folder/<id>.json), which
    /// replaces an earlier file of the same id.
    public func save(_ handoff: ShareHandoff, protect: (URL) throws -> Void) throws {
        guard exists else { throw ShareInboxError.missing }
        let target = try file(for: handoff.id)
        try protect(folder)
        try AtomicFile.write(try handoff.encoded(), to: target)
    }

    /// Removes folder/<id>.json; nothing when it is absent. Never throws.
    public func discard(id: String) {
        guard let target = try? file(for: id) else { return }
        try? FileManager.default.removeItem(at: target)
    }

    /// The readable handoffs, oldest sharedAt first, then id. Removes, and counts in one log line
    /// "shared link files unreadable, removed <n>" (only when n > 0): every name starting with "."
    /// (an atomic write's leftover), every ".json" over maxFileBytes, unreadable by decode, or whose
    /// stem is not the decoded id. Leaves other names alone. [] when the folder is missing.
    public func collect(logger: AppLogger?) -> [ShareHandoff] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        var removed = 0
        var found: [ShareHandoff] = []
        for name in names.sorted() {
            let url = folder.appendingPathComponent(name, isDirectory: false)
            if name.hasPrefix(".") {
                try? fm.removeItem(at: url)
                removed += 1
                continue
            }
            guard name.hasSuffix(".json") else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            var handoff: ShareHandoff?
            if let size, size <= Self.maxFileBytes, let data = try? Data(contentsOf: url) {
                handoff = ShareHandoff.decode(data)
            }
            if let handoff, handoff.id + ".json" == name {
                found.append(handoff)
            } else {
                try? fm.removeItem(at: url)
                removed += 1
            }
        }
        if removed > 0 { logger?.info("shared link files unreadable, removed \(removed)") }
        return found.sorted { a, b in
            a.sharedAt != b.sharedAt ? a.sharedAt < b.sharedAt : a.id < b.id
        }
    }
}
