import Foundation

/// What the CLI's request_key reads from an audio file.
public struct AudioIdentity: Sendable, Equatable {
    public let fileName: String
    public let size: Int64
    public let modifiedSeconds: Int64

    public init(fileName: String, size: Int64, modifiedSeconds: Int64) {
        self.fileName = fileName
        self.size = size
        self.modifiedSeconds = modifiedSeconds
    }

    /// Reads size and modification date. Throws EarmarkRequestError.fileMissing(field: "file")
    /// when either cannot be read.
    public init(of url: URL) throws {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let date = attributes[.modificationDate] as? Date
        else { throw EarmarkRequestError.fileMissing(field: "file") }
        self.init(fileName: url.lastPathComponent, size: size,
                  modifiedSeconds: Self.wholeSeconds(date.timeIntervalSince1970))
    }

    /// Python's int(): truncates toward zero (-1.5 gives -1).
    public static func wholeSeconds(_ interval: TimeInterval) -> Int64 {
        Int64(interval.rounded(.towardZero))
    }
}

public enum RequestKey {
    public static let length = 16

    /// request_key of the retired command-line tool; pinned by
    /// Tests/Fixtures/request-key-cases.json.
    public static func transcription(audio: AudioIdentity, prompt: String?, language: String?) -> String {
        var bytes = Array("\(audio.fileName)|\(audio.size)|\(audio.modifiedSeconds)|".utf8)
        bytes.append(contentsOf: Array((prompt ?? "").utf8))
        bytes.append(0x7C)
        bytes.append(contentsOf: Array((language ?? "").utf8))
        return String(PortableSHA256.hexDigest(bytes).prefix(length))
    }

    /// _summary_key of the retired command-line tool; pinned by
    /// Tests/Fixtures/request-key-cases.json.
    public static func summary(transcript: String, instructions: String) -> String {
        var bytes = Array(instructions.utf8)
        bytes.append(0)
        bytes.append(contentsOf: Array(transcript.utf8))
        return String(PortableSHA256.hexDigest(bytes).prefix(length))
    }

    /// The key of a call sent to /v1/calls (DESIGN 4.2). Not a CLI key: the CLI
    /// never makes a call job.
    public static func call(near: AudioIdentity, far: AudioIdentity, prompt: String?,
                            language: String?, harmonize: Bool) -> String {
        let text = "call|\(near.fileName)|\(near.size)|\(near.modifiedSeconds)|"
            + "\(far.fileName)|\(far.size)|\(far.modifiedSeconds)|"
            + "\(prompt ?? "")|\(language ?? "")|\(harmonize ? "true" : "false")"
        return String(PortableSHA256.hexDigest(Array(text.utf8)).prefix(length))
    }

    /// The key of a link sent to /v1/links (DESIGN 4.17): SHA-256 (first 16 hex digits)
    /// of the UTF-8 bytes "link|<url>|<prompt>|<language>", nil as "". Not a CLI key:
    /// the CLI never makes a link job.
    public static func link(url: String, prompt: String?, language: String?) -> String {
        let text = "link|\(url)|\(prompt ?? "")|\(language ?? "")"
        return String(PortableSHA256.hexDigest(Array(text.utf8)).prefix(length))
    }
}
