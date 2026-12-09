import Foundation

/// The meeting a finished link becomes: a folder with meeting.json,
/// transcript.json and transcript.md and no audio (DESIGN 4.17).
public enum LinkMeeting {
    public static let profile = "iphone"
    /// The CLI's label for a file that is not a recording.
    public static let speaker = "SPEAKER"
    public static let stagingPrefix = ".link-"

    /// earmark's source when it is 1...32 of a-z, 0-9, "_"; else nil.
    public static func safeSource(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars
        guard (1...32).contains(scalars.count), scalars.allSatisfy({
            switch $0.value {
            case 0x61...0x7A, 0x30...0x39, 0x5F: return true
            default: return false
            }
        }) else { return nil }
        return raw
    }

    public static func transcript(title: String, result: LinkResult, requestedLanguage: String?,
                                  generatedAt: String) -> TranscriptDocument {
        TranscriptDocument.assemble(
            title: title,
            results: [ChannelResult(channel: .far, speaker: speaker,
                                    outcome: .transcribed(result.transcript, jobLanguage: result.job.language))],
            requestedLanguage: requestedLanguage, generatedAt: generatedAt)
    }

    private static func exists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
    }

    /// MeetingFolderName(startedAt: addedAt, title: title, timeZone:), then its
    /// withCollisionSuffix(2...99): the first with nothing at root/<name>.
    /// Throws MeetingFolderError.nameTaken.
    public static func freeName(in root: URL, addedAt: Date, title: String, timeZone: TimeZone) throws -> String {
        let base = MeetingFolderName(startedAt: addedAt, title: title, timeZone: timeZone)
        for n in 1...99 {
            let candidate = (n == 1 ? base : base.withCollisionSuffix(n)).description
            if !exists(root.appendingPathComponent(candidate, isDirectory: true)) { return candidate }
        }
        throw MeetingFolderError.nameTaken(base.description)
    }

    static func stagingURL(root: URL, id: String) -> URL {
        root.appendingPathComponent(stagingPrefix + id, isDirectory: true)
    }

    /// Removes root/.link-<id> if present, creates it, calls protect(staging), writes
    /// meeting.json, transcript.json and transcript.md with AtomicFile, then
    /// FileManager.moveItem to root/<name>. On any error the staging folder is
    /// removed and the error thrown (CocoaError .fileWriteFileExists when <name>
    /// appeared meanwhile).
    public static func write(id: String, name: String, record: MeetingRecord,
                             transcript: TranscriptDocument, root: URL,
                             protect: (URL) throws -> Void) throws -> MeetingFolder {
        let fm = FileManager.default
        let staging = stagingURL(root: root, id: id)
        let target = root.appendingPathComponent(name, isDirectory: true)
        if exists(staging) { try fm.removeItem(at: staging) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try protect(staging)
            let folder = MeetingFolder(url: staging)
            try AtomicFile.write(record.encoded(), to: folder.fileURL(MeetingFolder.recordFileName))
            try AtomicFile.write(transcript.jsonText(),
                                 to: folder.fileURL(MeetingFolder.transcriptJSONFileName))
            try AtomicFile.write(transcript.markdown(folderName: name),
                                 to: folder.fileURL(MeetingFolder.transcriptMarkdownFileName))
            try fm.moveItem(at: staging, to: target)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return MeetingFolder(url: target)
    }

    /// root/<name> is a directory whose meeting.json isLink with sourceURL == link.text.
    public static func isMade(name: String, link: LinkAddress, root: URL) -> Bool {
        guard !name.isEmpty, !name.contains("/"),
              let folder = PhoneMeetingsLocation.folder(named: name, in: root),
              let record = (try? folder.readRecord()) ?? nil else { return false }
        return record.isLink && record.sourceURL == link.text
    }

    /// The identity of source_url of every visible folder directly in root whose meeting.json is a link.
    /// A source_url that no longer passes LinkAddress.check is skipped.
    public static func madeLinks(in root: URL) -> Set<LinkIdentity> {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        var found: Set<LinkIdentity> = []
        for name in names where !name.hasPrefix(".") {
            if let source = PhoneMeetingsLocation.folder(named: name, in: root)?.linkSource(),
               case .success(let link) = LinkAddress.check(source) {
                found.insert(link.identity)
            }
        }
        return found
    }

    /// Removes every directory root/.link-<id> whose id is not in `keeping`.
    public static func sweepStaging(in root: URL, keeping: Set<String>) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasPrefix(stagingPrefix) {
            let id = String(name.dropFirst(stagingPrefix.count))
            if keeping.contains(id) { continue }
            try? fm.removeItem(at: root.appendingPathComponent(name, isDirectory: true))
        }
    }
}
