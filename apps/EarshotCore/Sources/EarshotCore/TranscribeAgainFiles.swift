import Foundation

public enum TranscribeAgainFileError: Error, Sendable, Equatable {
    /// transcript.json is not a file.
    case noTranscript
    /// Every number up to keptTranscriptLimit is used.
    case noFreeName
    case couldNotWrite
}

/// One pair of kept copies of the transcript (DESIGN 4.16).
public struct KeptTranscript: Sendable, Equatable {
    /// 1 for the unnumbered pair.
    public let number: Int
    public let jsonName: String
    /// nil when there was no transcript.md.
    public let markdownName: String?

    public init(number: Int, jsonName: String, markdownName: String?) {
        self.number = number
        self.jsonName = jsonName
        self.markdownName = markdownName
    }
}

public enum TranscribeAgainSettlement: Sendable, Equatable {
    /// No request file.
    case none
    /// The request stands: transcript.json is missing, earlier or unreadable.
    case pending
    case finished(repairedMarkdown: Bool)
    /// The transcript is from the mix and the request file could not be removed.
    case couldNotClear
}

extension MeetingFolder {
    public static let transcribeAgainMarkerFileName = ".earshot-transcribe-again"
    public static let earlierNotesFileName = ".earshot-earlier-notes"
    public static let keptTranscriptBaseName = "earlier-transcript"
    public static let keptTranscriptLimit = 99

    /// 1 is "earlier-transcript.json"; n >= 2 is "earlier-transcript-<n>.json".
    public static func keptTranscriptJSONName(_ number: Int) -> String {
        keptName(number, "json")
    }

    /// 1 is "earlier-transcript.md"; n >= 2 is "earlier-transcript-<n>.md".
    public static func keptTranscriptMarkdownName(_ number: Int) -> String {
        keptName(number, "md")
    }

    private static func keptName(_ number: Int, _ ext: String) -> String {
        number <= 1 ? "\(keptTranscriptBaseName).\(ext)" : "\(keptTranscriptBaseName)-\(number).\(ext)"
    }

    private func isRegularFile(_ name: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: fileURL(name).path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    private func nameExists(_ name: String) -> Bool {
        var info = stat()
        return lstat(fileURL(name).path, &info) == 0
    }

    /// Numbers n in 1...keptTranscriptLimit for which either name of pair n exists, ascending.
    public func keptTranscriptNumbers() -> [Int] {
        (1...Self.keptTranscriptLimit).filter {
            nameExists(Self.keptTranscriptJSONName($0)) || nameExists(Self.keptTranscriptMarkdownName($0))
        }
    }

    // MARK: The request

    /// .earshot-transcribe-again is a regular file (a directory of that name does not count).
    public var isTranscribeAgainRequested: Bool { isRegularFile(Self.transcribeAgainMarkerFileName) }

    /// Writes the empty file. Throws when the folder is missing or unwritable.
    public func markTranscribeAgain() throws {
        try AtomicFile.write(Data(), to: fileURL(Self.transcribeAgainMarkerFileName))
    }

    /// Removes the file when it is a regular file; a no-op otherwise.
    public func clearTranscribeAgain() throws {
        guard isTranscribeAgainRequested else { return }
        try FileManager.default.removeItem(at: fileURL(Self.transcribeAgainMarkerFileName))
    }

    // MARK: Kept copies

    /// Copies transcript.json and transcript.md byte for byte to the next free
    /// earlier-transcript pair, never replacing a file. The newest pair is
    /// reused when it already holds exactly these bytes.
    @discardableResult
    public func keepTranscript() throws -> KeptTranscript {
        guard isRegularFile(Self.transcriptJSONFileName) else { throw TranscribeAgainFileError.noTranscript }
        let json: Data
        var markdown: Data?
        do {
            json = try Data(contentsOf: fileURL(Self.transcriptJSONFileName))
            if isRegularFile(Self.transcriptMarkdownFileName) {
                markdown = try Data(contentsOf: fileURL(Self.transcriptMarkdownFileName))
            }
        } catch {
            throw TranscribeAgainFileError.couldNotWrite
        }

        let numbers = keptTranscriptNumbers()
        let highest = numbers.max()
        if let highest {
            let jsonName = Self.keptTranscriptJSONName(highest)
            let markdownName = Self.keptTranscriptMarkdownName(highest)
            if isRegularFile(jsonName), (try? Data(contentsOf: fileURL(jsonName))) == json {
                let sameMarkdown: Bool
                if let markdown {
                    sameMarkdown = isRegularFile(markdownName)
                        && (try? Data(contentsOf: fileURL(markdownName))) == markdown
                } else {
                    sameMarkdown = !nameExists(markdownName)
                }
                if sameMarkdown {
                    return KeptTranscript(number: highest, jsonName: jsonName,
                                          markdownName: markdown == nil ? nil : markdownName)
                }
            }
        }

        var number = (highest ?? 0) + 1
        var published = false
        while number <= Self.keptTranscriptLimit {
            do {
                switch try ExclusiveFile.publish(json, to: fileURL(Self.keptTranscriptJSONName(number))) {
                case .exists: number += 1
                case .published: published = true
                }
            } catch {
                throw TranscribeAgainFileError.couldNotWrite
            }
            if published { break }
        }
        guard published else { throw TranscribeAgainFileError.noFreeName }

        if let markdown {
            do {
                switch try ExclusiveFile.publish(markdown, to: fileURL(Self.keptTranscriptMarkdownName(number))) {
                case .exists: throw TranscribeAgainFileError.couldNotWrite
                case .published: break
                }
            } catch {
                throw TranscribeAgainFileError.couldNotWrite
            }
        }
        return KeptTranscript(number: number, jsonName: Self.keptTranscriptJSONName(number),
                              markdownName: markdown == nil ? nil : Self.keptTranscriptMarkdownName(number))
    }

    // MARK: The summary

    /// With notes.md a file, writes its SHA-256 (lowercase hex, then a newline)
    /// to .earshot-earlier-notes. Without notes.md, removes the record if present.
    public func recordEarlierNotes() throws {
        let record = fileURL(Self.earlierNotesFileName)
        guard isRegularFile(Self.notesFileName) else {
            if nameExists(Self.earlierNotesFileName) { try FileManager.default.removeItem(at: record) }
            return
        }
        let notes = try Data(contentsOf: fileURL(Self.notesFileName))
        try AtomicFile.write(PortableSHA256.hexDigest(notes) + "\n", to: record)
    }

    /// True when the transcript is from the mix, no request waits, and the
    /// recorded hash equals that of notes.md as it is now. False on any read problem.
    public func summaryIsFromEarlierTranscript(_ transcript: TranscriptDocument?) -> Bool {
        guard transcript?.isFromMix == true, !isTranscribeAgainRequested,
              isRegularFile(Self.notesFileName), isRegularFile(Self.earlierNotesFileName),
              let recorded = try? Data(contentsOf: fileURL(Self.earlierNotesFileName)),
              let text = String(data: recorded, encoding: .utf8),
              let notes = try? Data(contentsOf: fileURL(Self.notesFileName)) else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == PortableSHA256.hexDigest(notes)
    }

    // MARK: Settling

    /// With a request file and a transcript.json made from the mix: rewrites
    /// transcript.md from it when that file is missing or still holds the
    /// newest kept copy, then removes the request file. Never throws.
    public func settleTranscribeAgain() -> TranscribeAgainSettlement {
        guard isTranscribeAgainRequested else { return .none }
        guard TranscriptOrigin.of(self) == .mix, let document = (try? readTranscript()) ?? nil else {
            return .pending
        }
        let wanted = Data(document.markdown(folderName: name).utf8)
        let markdownURL = fileURL(Self.transcriptMarkdownFileName)
        let current: Data? = isRegularFile(Self.transcriptMarkdownFileName) ? try? Data(contentsOf: markdownURL) : nil
        var repaired = false
        if current != wanted {
            var mayRewrite = !isRegularFile(Self.transcriptMarkdownFileName)
            if !mayRewrite, let current, let highest = keptTranscriptNumbers().max(),
               let kept = try? Data(contentsOf: fileURL(Self.keptTranscriptMarkdownName(highest))) {
                mayRewrite = current == kept
            }
            if mayRewrite, (try? AtomicFile.write(wanted, to: markdownURL)) != nil { repaired = true }
        }
        do {
            try clearTranscribeAgain()
        } catch {
            return .couldNotClear
        }
        return .finished(repairedMarkdown: repaired)
    }
}
