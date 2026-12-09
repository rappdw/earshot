import Foundation

/// One link that is not yet a meeting: what was added, what was sent, and where
/// its earmark job stands. The meeting folder is made only when the transcript
/// is ready (DESIGN 4.17).
public struct LinkEntry: Sendable, Equatable {
    /// A UUID string (36 characters: hex digits and "-" at 8, 13, 18, 23); any case.
    public let id: String
    public var link: LinkAddress
    /// Whole seconds.
    public var addedAt: Date
    /// nil: decided from the settings when the meeting is made.
    public var context: MeetingContext?
    /// As sent: InitialPrompt.trim(...).text; nil when none.
    public var initialPrompt: String?
    /// As sent: lowercased; nil when detected.
    public var language: String?
    public var job: JobState
    /// The meeting folder name chosen when the meeting is made.
    public var folder: String?

    public init(id: String, link: LinkAddress, addedAt: Date, context: MeetingContext?,
                initialPrompt: String?, language: String?, job: JobState, folder: String? = nil) {
        self.id = id
        self.link = link
        self.addedAt = addedAt
        self.context = context
        self.initialPrompt = initialPrompt
        self.language = language
        self.job = job
        self.folder = folder
    }

    public var options: LinkOptions { LinkOptions(initialPrompt: initialPrompt, language: language) }
    public var spec: LinkJob { LinkJob(link: link, options: options) }

    static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    /// id = UUID().uuidString; context = RecordingChoices.phoneStart(settings);
    /// prompt and language from settings, trimmed and normalized (throws
    /// EarmarkRequestError.unknownLanguage); job = a submitting state for the
    /// request key, started now in whole seconds; addedAt = the same.
    public static func new(_ link: LinkAddress, settings: EarshotSettings, now: Date) throws -> LinkEntry {
        let stamp = wholeSeconds(now)
        let language = try WhisperLanguage.normalize(settings.language)
        let prompt = InitialPrompt.trim(settings.glossary).text
        let options = LinkOptions(initialPrompt: prompt, language: language)
        let key = try LinkJob(link: link, options: options).requestKey()
        return LinkEntry(id: UUID().uuidString, link: link, addedAt: stamp,
                         context: RecordingChoices.phoneStart(settings), initialPrompt: prompt,
                         language: language,
                         job: JobState(key: key, phase: .submitting, startedAt: stamp), folder: nil)
    }

    /// The same id, link, addedAt, context and folder; prompt and language from
    /// `settings` now; job = a new submitting state for the new key.
    public func restarted(settings: EarshotSettings, now: Date) throws -> LinkEntry {
        let language = try WhisperLanguage.normalize(settings.language)
        let prompt = InitialPrompt.trim(settings.glossary).text
        let options = LinkOptions(initialPrompt: prompt, language: language)
        let key = try LinkJob(link: link, options: options).requestKey()
        var copy = self
        copy.initialPrompt = prompt
        copy.language = language
        copy.job = JobState(key: key, phase: .submitting, startedAt: Self.wholeSeconds(now))
        return copy
    }
}

public enum LinkLedgerError: Error, Sendable, Equatable {
    /// The file exists and cannot be read, or has another schema. It is never written.
    case unreadable
    case alreadyListed
    case entryGone
    /// Another entry already holds this job id; this entry was removed.
    case duplicateJob
}

/// Meetings/.earshot-links.json. Every call locks, reads the file, and (for a
/// change) writes it with AtomicFile. One instance per file per process.
public final class LinkLedger: @unchecked Sendable {
    public static let schema = 1

    public let fileURL: URL
    private let logger: AppLogger?
    private let lock = NSLock()
    private var loggedUnreadable = false

    public init(fileURL: URL, logger: AppLogger? = nil) {
        self.fileURL = fileURL
        self.logger = logger
    }

    // MARK: Public

    /// [] when the file is missing or is not JSON. Throws .unreadable as above.
    public func entries() throws -> [LinkEntry] {
        try lock.withLock { try read() }
    }

    /// Throws .alreadyListed when an entry's link.text equals this one's.
    public func add(_ entry: LinkEntry) throws {
        try lock.withLock {
            var all = try read()
            if all.contains(where: { $0.link.text == entry.link.text }) { throw LinkLedgerError.alreadyListed }
            all.append(entry)
            try write(all)
        }
    }

    /// Throws .entryGone when no entry has the id.
    public func update(id: String, _ change: (inout LinkEntry) throws -> Void) throws {
        try lock.withLock {
            var all = try read()
            guard let index = all.firstIndex(where: { $0.id == id }) else { throw LinkLedgerError.entryGone }
            try change(&all[index])
            try write(all)
        }
    }

    /// The removed entry, nil when there was none.
    @discardableResult
    public func remove(id: String) throws -> LinkEntry? {
        try lock.withLock {
            var all = try read()
            guard let index = all.firstIndex(where: { $0.id == id }) else { return nil }
            let removed = all.remove(at: index)
            try write(all)
            return removed
        }
    }

    public func store(for id: String) -> LinkJobStore {
        LinkJobStore(ledger: self, id: id)
    }

    // MARK: Job slot (LinkJobStore)

    func job(for id: String) throws -> JobState? {
        try lock.withLock { try read().first { $0.id == id }?.job }
    }

    func saveJob(_ state: JobState, for id: String) throws {
        try lock.withLock {
            var all = try read()
            guard let index = all.firstIndex(where: { $0.id == id }) else { throw LinkLedgerError.entryGone }
            if let jobID = state.jobID,
               all.contains(where: { $0.id != id && $0.job.jobID == jobID }) {
                all.remove(at: index)
                try write(all)
                throw LinkLedgerError.duplicateJob
            }
            all[index].job = state
            try write(all)
        }
    }

    // MARK: File

    private static func isUUID(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count == 36 else { return false }
        for (index, scalar) in scalars.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                if scalar != "-" { return false }
            } else {
                switch scalar.value {
                case 0x30...0x39, 0x41...0x46, 0x61...0x66: continue
                default: return false
                }
            }
        }
        return true
    }

    /// Callers hold the lock.
    private func read() throws -> [LinkEntry] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) else { return [] }
        if isDirectory.boolValue { throw LinkLedgerError.unreadable }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch { throw LinkLedgerError.unreadable }
        guard let parsed = try? JSONSerialization.jsonObject(with: data),
              let top = parsed as? [String: Any] else {
            if !loggedUnreadable {
                loggedUnreadable = true
                logger?.error("link ledger unreadable, starting empty")
            }
            return []
        }
        guard let schema = top["schema"] as? Int, schema == Self.schema,
              let links = top["links"] as? [Any] else { throw LinkLedgerError.unreadable }
        var entries: [LinkEntry] = []
        for item in links {
            guard let object = item as? [String: Any], let entry = Self.entry(from: object) else { continue }
            if entries.contains(where: { $0.id == entry.id || $0.link.text == entry.link.text }) { continue }
            entries.append(entry)
        }
        return entries
    }

    private static func entry(from object: [String: Any]) -> LinkEntry? {
        guard let id = object["id"] as? String, isUUID(id),
              let url = object["url"] as? String, case .success(let link) = LinkAddress.check(url),
              let addedText = object["added_at"] as? String, let added = parseEarmarkDate(addedText),
              let jobObject = object["job"], JSONSerialization.isValidJSONObject(jobObject),
              let jobData = try? JSONSerialization.data(withJSONObject: jobObject),
              let job = try? JSONDecoder().decode(JobState.self, from: jobData)
        else { return nil }
        var context: MeetingContext?
        if let text = object["context"] as? String { context = MeetingContext(rawValue: text) }
        var folder: String?
        if let name = object["folder"] as? String, !name.contains("/"),
           MeetingFolderName(parsing: name) != nil {
            folder = name
        }
        return LinkEntry(id: id, link: link, addedAt: LinkEntry.wholeSeconds(added), context: context,
                         initialPrompt: object["initial_prompt"] as? String,
                         language: object["language"] as? String, job: job, folder: folder)
    }

    private static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return formatter.string(from: date)
    }

    /// Callers hold the lock. Keys sorted, compact, "/" not escaped, optional
    /// fields written as null.
    private func write(_ entries: [LinkEntry]) throws {
        var links: [[String: Any]] = []
        for entry in entries {
            let jobData = try JSONEncoder().encode(entry.job)
            let job = try JSONSerialization.jsonObject(with: jobData)
            links.append([
                "id": entry.id,
                "url": entry.link.text,
                "added_at": Self.format(entry.addedAt),
                "context": entry.context.map { $0.rawValue as Any } ?? NSNull(),
                "initial_prompt": entry.initialPrompt.map { $0 as Any } ?? NSNull(),
                "language": entry.language.map { $0 as Any } ?? NSNull(),
                "job": job,
                "folder": entry.folder.map { $0 as Any } ?? NSNull(),
            ])
        }
        let top: [String: Any] = ["schema": Self.schema, "links": links]
        let data = try JSONSerialization.data(withJSONObject: top,
                                              options: [.sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try AtomicFile.write(data, to: fileURL)
    }
}

/// The job slot of one entry, for JobRunner.
public struct LinkJobStore: JobStateStore {
    public let ledger: LinkLedger
    public let id: String

    public init(ledger: LinkLedger, id: String) {
        self.ledger = ledger
        self.id = id
    }

    /// The entry's job; nil when the entry is gone. Throws .unreadable.
    public func load() throws -> JobState? { try ledger.job(for: id) }

    /// Sets the entry's job. Throws .entryGone when the entry is gone. When
    /// state.jobID is non-nil and another entry's job has that id, removes this
    /// entry and throws .duplicateJob (the other entry follows the job).
    public func save(_ state: JobState) throws { try ledger.saveJob(state, for: id) }

    /// Removes the entry; no error when it is gone.
    public func clear() throws { try ledger.remove(id: id) }
}
