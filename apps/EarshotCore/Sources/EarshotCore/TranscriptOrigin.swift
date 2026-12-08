import Foundation

/// Where a meeting's transcript.json came from, for Transcribe Again
/// (DESIGN 4.16). Reads the head of the file so a library of long calls is
/// not parsed on every scan.
public enum TranscriptOrigin: Sendable, Equatable {
    /// transcript.json is not a file.
    case none
    /// channels.near_audio is "mix".
    case mix
    /// Readable, not from the mix.
    case earlier
    /// Cannot be read or parsed.
    case unreadable

    /// The most of the file `of(_:)` reads before it parses the whole file.
    public static let headLimit = 65_536

    /// .mix when the document is from the mix, else .earlier.
    public init(_ document: TranscriptDocument) {
        self = document.isFromMix ? .mix : .earlier
    }

    /// Reads at most headLimit bytes and probes them; when they do not decide,
    /// parses the whole file. I/O: call off the main actor.
    public static func of(_ folder: MeetingFolder) -> TranscriptOrigin {
        let url = folder.fileURL(MeetingFolder.transcriptJSONFileName)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return .none }
        let head: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            head = try handle.read(upToCount: headLimit) ?? Data()
        } catch {
            return .unreadable
        }
        if let decided = probe(head: head) { return decided }
        guard let data = try? Data(contentsOf: url),
              let document = try? TranscriptDocument(data: data) else { return .unreadable }
        return TranscriptOrigin(document)
    }

    /// The head rule. The head is split on newlines (a head of headLimit bytes
    /// or more loses what follows its last newline, a partial line). Lines are
    /// walked in order; nil when the bytes do not decide.
    public static func probe(head: Data) -> TranscriptOrigin? {
        var bytes = head
        if bytes.count >= headLimit {
            guard let last = bytes.lastIndex(of: 0x0A) else { return nil }
            bytes = bytes.prefix(upTo: last)
        }
        var inChannels = false
        var sawMix = false
        for slice in bytes.split(separator: 0x0A, omittingEmptySubsequences: false) {
            let line = String(decoding: slice, as: UTF8.self)
            if line == "  \"channels\": {" {
                inChannels = true
            } else if line.hasPrefix("  }") {
                inChannels = false
            } else if inChannels, line.hasPrefix("    \"near_audio\": ") {
                if line == "    \"near_audio\": \"mix\"" || line == "    \"near_audio\": \"mix\"," {
                    sawMix = true
                } else {
                    return nil
                }
            } else if line.hasPrefix("  \"segments\": ") {
                return sawMix ? .mix : .earlier
            }
        }
        return nil
    }
}
