import Foundation

enum RequestKeyCases {
    struct SHA: Decodable {
        let name: String
        let hex: String?
        let repeatHex: String?
        let count: Int?
        let digest: String

        private enum CodingKeys: String, CodingKey { case name, hex, repeatHex = "repeat_hex", count, digest }

        /// The input bytes.
        var bytes: [UInt8] {
            if let hex { return Self.decode(hex) }
            let unit = Self.decode(repeatHex ?? "")
            var out: [UInt8] = []
            out.reserveCapacity(unit.count * (count ?? 0))
            for _ in 0..<(count ?? 0) { out.append(contentsOf: unit) }
            return out
        }

        private static func decode(_ hex: String) -> [UInt8] {
            let chars = Array(hex.utf8)
            var out: [UInt8] = []
            var i = 0
            func nibble(_ c: UInt8) -> UInt8 { c <= 0x39 ? c - 0x30 : c - 0x61 + 10 }
            while i + 1 < chars.count {
                out.append(nibble(chars[i]) << 4 | nibble(chars[i + 1]))
                i += 2
            }
            return out
        }
    }

    struct Summary: Decodable {
        let name: String
        let instructions: String
        let transcript: String?
        let transcriptRepeat: String?
        let transcriptCount: Int?
        let key: String

        private enum CodingKeys: String, CodingKey {
            case name, instructions, transcript, key
            case transcriptRepeat = "transcript_repeat", transcriptCount = "transcript_count"
        }

        var transcriptText: String {
            if let transcript { return transcript }
            return String(repeating: transcriptRepeat ?? "", count: transcriptCount ?? 0)
        }
    }

    struct Transcription: Decodable {
        let name: String
        let fileName: String
        let size: Int64
        let mtimeNs: Int64
        let modifiedSeconds: Int64
        let prompt: String?
        let language: String?
        let key: String

        private enum CodingKeys: String, CodingKey {
            case name, size, prompt, language, key
            case fileName = "file_name", mtimeNs = "mtime_ns", modifiedSeconds = "modified_seconds"
        }
    }

    struct Contents: Decodable {
        let sha256: [SHA]
        let summary: [Summary]
        let transcription: [Transcription]
    }

    static func load() throws -> Contents {
        let data = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("request-key-cases.json"))
        return try JSONDecoder().decode(Contents.self, from: data)
    }
}
