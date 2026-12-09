import Foundation

public enum MeetingFolderError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A file exists but cannot be used. `reason` never holds file content.
    case unreadable(file: String, reason: String)
    case emptySummary
    /// createMeeting found the name and its 98 suffixed forms taken.
    case nameTaken(String)

    public var description: String {
        switch self {
        case .unreadable(let file, let reason): return "\(file) cannot be used: \(reason)"
        case .emptySummary: return "the summary has no text"
        case .nameTaken(let name): return "the folder name \(name) and its numbered forms are all taken"
        }
    }
}

public struct MeetingFolder: Sendable, Hashable {
    public static let recordFileName = "meeting.json"
    public static let transcriptJSONFileName = "transcript.json"
    public static let transcriptMarkdownFileName = "transcript.md"
    public static let notesFileName = "notes.md"
    public static let ignoreMarkerFileName = ".earshot-ignore"
    public static let monitorBaseName = "monitor_stereo"

    public let url: URL

    public init(url: URL) { self.url = url }

    /// The folder's own name (standardized, no trailing slash).
    public var name: String { url.standardizedFileURL.lastPathComponent }
    public var parsedName: MeetingFolderName? { MeetingFolderName(parsing: name) }

    public func fileURL(_ fileName: String) -> URL { url.appendingPathComponent(fileName) }

    // MARK: Creating

    /// Creates `parent` if needed, then a new folder named from startedAt and
    /// title; a taken name gets withCollisionSuffix(2...99). An existing folder
    /// is never reused.
    public static func create(in parent: URL, startedAt: Date, title: String?,
                              timeZone: TimeZone) throws -> MeetingFolder {
        let fm = FileManager.default
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let base = MeetingFolderName(startedAt: startedAt, title: title, timeZone: timeZone)
        for n in 1...99 {
            let candidate = n == 1 ? base : base.withCollisionSuffix(n)
            let url = parent.appendingPathComponent(candidate.description, isDirectory: true)
            if fm.fileExists(atPath: url.path) { continue }
            do {
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
                return MeetingFolder(url: url)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw MeetingFolderError.nameTaken(base.description)
    }

    // MARK: meeting.json

    private func exists(_ fileName: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: fileURL(fileName).path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    private func readFile(_ fileName: String) throws -> Data {
        do {
            return try Data(contentsOf: fileURL(fileName))
        } catch {
            throw MeetingFolderError.unreadable(file: fileName, reason: "it could not be read")
        }
    }

    /// Wraps a parser failure so the error names the file and the position only.
    private func unreadable(_ fileName: String, _ error: any Error) -> MeetingFolderError {
        if let e = error as? MeetingFolderError { return e }
        if let e = error as? JSONParseError { return .unreadable(file: fileName, reason: e.description) }
        return .unreadable(file: fileName, reason: "it is not valid JSON")
    }

    /// nil when meeting.json does not exist. Throws unreadable(file: "meeting.json", ...)
    /// when it exists but cannot be read, is not UTF-8 JSON, or is not an object.
    public func readRecord() throws -> MeetingRecord? {
        guard exists(Self.recordFileName) else { return nil }
        let data = try readFile(Self.recordFileName)
        do { return try MeetingRecord(data: data) } catch { throw unreadable(Self.recordFileName, error) }
    }

    public func writeRecord(_ record: MeetingRecord) throws {
        try AtomicFile.write(record.encoded(), to: fileURL(Self.recordFileName))
    }

    /// write_outputs' title: meeting.json title stripped; "" on any problem.
    public func transcriptTitle() -> String {
        guard let record = try? readRecord(), let title = record.title else { return "" }
        return PythonText.strip(title)
    }

    /// meeting_mode(d) == "in-person"; false on any problem.
    public func isInPerson() -> Bool {
        ((try? readRecord()) ?? nil)?.isInPerson ?? false
    }

    /// readRecord()?.sourceURL; nil on any problem.
    public func linkSource() -> String? {
        ((try? readRecord()) ?? nil)?.sourceURL
    }

    public func speakerLabel(for channel: MeetingChannel, userName: String?) -> String {
        SpeakerLabel.label(for: channel, isInPerson: isInPerson(), userName: userName)
    }

    public func audio(_ channel: MeetingChannel) -> URL? { MeetingAudio.find(channel, in: url) }

    // MARK: Transcript and notes

    public func makeTranscript(results: [ChannelResult], localSkips: ChannelMap<String> = ChannelMap(),
                               requestedLanguage: String?, harmonizedDrops: Int = 0,
                               generatedAt: String) -> TranscriptDocument {
        TranscriptDocument.assemble(title: transcriptTitle(), results: results, localSkips: localSkips,
                                    requestedLanguage: requestedLanguage,
                                    harmonizedDrops: harmonizedDrops, generatedAt: generatedAt)
    }

    /// nil when transcript.json does not exist; unreadable(file: "transcript.json", ...) otherwise on failure.
    public func readTranscript() throws -> TranscriptDocument? {
        guard exists(Self.transcriptJSONFileName) else { return nil }
        let data = try readFile(Self.transcriptJSONFileName)
        do { return try TranscriptDocument(data: data) } catch { throw unreadable(Self.transcriptJSONFileName, error) }
    }

    /// transcript.json, then transcript.md, each atomic. If the second write
    /// fails the first stays, and the error is thrown.
    public func writeTranscript(_ document: TranscriptDocument) throws {
        try AtomicFile.write(document.jsonText(), to: fileURL(Self.transcriptJSONFileName))
        try AtomicFile.write(document.markdown(folderName: name), to: fileURL(Self.transcriptMarkdownFileName))
    }

    /// notes.md, atomic.
    public func writeNotes(_ summary: EarmarkSummary, generatedAt: String) throws {
        try AtomicFile.write(try NotesFile.render(summary, generatedAt: generatedAt),
                             to: fileURL(Self.notesFileName))
    }

    /// nil when notes.md is not a file; its text verbatim, with no newline change.
    /// Throws unreadable(file: "notes.md", ...) when it cannot be read or is not UTF-8.
    public func readNotes() throws -> String? {
        guard exists(Self.notesFileName) else { return nil }
        let data = try readFile(Self.notesFileName)
        guard String(data: data, encoding: .utf8) != nil else {
            throw MeetingFolderError.unreadable(file: Self.notesFileName, reason: "it is not valid UTF-8")
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Summary input

    /// read_transcript: transcript.md (universal newlines) if it is a file, else
    /// lines from transcript.json, else nil. Throws unreadable on bad UTF-8 or JSON.
    public func summaryInput() throws -> String? {
        if exists(Self.transcriptMarkdownFileName) {
            let data = try readFile(Self.transcriptMarkdownFileName)
            guard String(data: data, encoding: .utf8) != nil else {
                throw MeetingFolderError.unreadable(file: Self.transcriptMarkdownFileName, reason: "it is not valid UTF-8")
            }
            // decoding(as:) keeps a leading BOM, as Python's utf-8 codec does
            return PythonText.universalNewlines(String(decoding: data, as: UTF8.self))
        }
        guard exists(Self.transcriptJSONFileName) else { return nil }
        let data = try readFile(Self.transcriptJSONFileName)
        let top: JSONValue
        do { top = try JSONText.parse(data) } catch { throw unreadable(Self.transcriptJSONFileName, error) }
        guard case .object(let object) = top else {
            throw MeetingFolderError.unreadable(file: Self.transcriptJSONFileName, reason: "the top level is not an object")
        }
        var items: [JSONValue] = []
        if let segments = object["segments"] {
            guard case .array(let a) = segments else {
                throw MeetingFolderError.unreadable(file: Self.transcriptJSONFileName, reason: "segments is not an array")
            }
            items = a
        }
        var lines: [String] = []
        for item in items {
            guard case .object(let segment) = item else { continue }
            let text = PythonText.strip(segment["text"]?.stringValue ?? "")
            if text.isEmpty { continue }
            lines.append("\(Self.pythonStr(segment["speaker"], absent: "?")): \(text)")
        }
        return lines.joined(separator: "\n")
    }

    /// `str(value)` as Python's f-string shows a speaker.
    private static func pythonStr(_ value: JSONValue?, absent: String) -> String {
        switch value {
        case nil: return absent
        case .null?: return "None"
        case .string(let s)?: return s
        case .bool(let b)?: return b ? "True" : "False"
        case .number(let n)?: return n.text
        case .some(let other): return JSONText.pythonDump(other)
        }
    }
}
