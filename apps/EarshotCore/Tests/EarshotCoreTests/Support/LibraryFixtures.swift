import Foundation
import EarshotCore

/// Builds meeting folders in a temporary directory, and hand-made FLAC and WAV headers.
enum LibraryFixtures {
    static let now = Date(timeIntervalSince1970: 1_795_900_000)

    /// Runs `body` with a fresh temporary directory, removed afterwards.
    static func withDirectory<T>(_ body: (URL) throws -> T) throws -> T {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        return try body(dir)
    }

    /// A meeting folder under `parent` named `name`, with the given files.
    /// `record` is written as given (Data, so invalid content is possible).
    @discardableResult
    static func meeting(_ name: String, in parent: URL, record: Data? = nil,
                        files: [String: Data] = [:], modifiedAt: [String: Date] = [:]) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let record { try record.write(to: url.appendingPathComponent("meeting.json")) }
        for (file, data) in files { try data.write(to: url.appendingPathComponent(file)) }
        for (file, date) in modifiedAt {
            try FileManager.default.setAttributes([.modificationDate: date],
                                                  ofItemAtPath: url.appendingPathComponent(file).path)
        }
        return url
    }

    /// meeting.json with the CLI's field names. A nil value is written as null.
    static func record(title: String?, mode: String? = "call", startedAt: String?,
                       endedAt: String?, durationSec: Double?) -> Data {
        func text(_ s: String?) -> String { s.map { "\"\($0)\"" } ?? "null" }
        let duration = durationSec.map { String($0) } ?? "null"
        let json = """
        {"title": \(text(title)), "mode": \(text(mode)), "started_at": \(text(startedAt)), \
        "ended_at": \(text(endedAt)), "duration_sec": \(duration)}
        """
        return Data(json.utf8)
    }

    static func flacHeader(sampleRate: Int, totalSamples: UInt64, padTo: Int = 0) -> Data {
        var b = [UInt8](repeating: 0, count: 42)
        b[0...3] = ArraySlice(Array("fLaC".utf8))
        b[4] = 0x80   // last-block flag, type 0 (STREAMINFO)
        b[7] = 34
        b[18] = UInt8((sampleRate >> 12) & 0xFF)
        b[19] = UInt8((sampleRate >> 4) & 0xFF)
        b[20] = UInt8((sampleRate & 0x0F) << 4)
        b[21] = UInt8((totalSamples >> 32) & 0x0F)
        b[22] = UInt8((totalSamples >> 24) & 0xFF)
        b[23] = UInt8((totalSamples >> 16) & 0xFF)
        b[24] = UInt8((totalSamples >> 8) & 0xFF)
        b[25] = UInt8(totalSamples & 0xFF)
        var data = Data(b)
        if data.count < padTo { data.append(Data(count: padTo - data.count)) }
        return data
    }

    private static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    /// A WAV header (the audio data is zeros). `declaredDataSize` overrides what the data chunk says.
    static func wav(byteRate: Int, dataBytes: Int, declaredDataSize: UInt32? = nil,
                    extraChunkBefore: (id: String, size: Int)? = nil) -> Data {
        var b = [UInt8]()
        b += Array("RIFF".utf8) + le32(UInt32(36 + dataBytes)) + Array("WAVE".utf8)
        b += Array("fmt ".utf8) + le32(16)
        b += [1, 0, 1, 0] + le32(UInt32(byteRate / 2)) + le32(UInt32(byteRate)) + [2, 0, 16, 0]
        if let extra = extraChunkBefore {
            b += Array(extra.id.utf8) + le32(UInt32(extra.size)) + [UInt8](repeating: 0, count: extra.size)
            if extra.size % 2 == 1 { b.append(0) }
        }
        b += Array("data".utf8) + le32(declaredDataSize ?? UInt32(dataBytes))
        var data = Data(b)
        data.append(Data(count: dataBytes))
        return data
    }

    /// Same as `wav`, but a `data` chunk before any `fmt ` chunk.
    static func wavDataBeforeFmt() -> Data {
        var b = [UInt8]()
        b += Array("RIFF".utf8) + le32(100) + Array("WAVE".utf8)
        b += Array("data".utf8) + le32(8) + [UInt8](repeating: 0, count: 8)
        b += Array("fmt ".utf8) + le32(16) + [UInt8](repeating: 1, count: 16)
        return Data(b)
    }

    static func audio(bytes: Int) -> Data { Data(count: bytes) }

    static func transcriptJSON(segments: [(speaker: String, start: Double, text: String)]) -> Data {
        let items = segments.map { s -> String in
            let text = s.text.replacingOccurrences(of: "\n", with: "\\n")
            return "{\"speaker\": \"\(s.speaker)\", \"start\": \(s.start), \"end\": \(s.start + 1), \"text\": \"\(text)\"}"
        }
        return Data("{\"schema\": 1, \"segments\": [\(items.joined(separator: ","))]}".utf8)
    }

    static func sharedFixture(_ path: String) throws -> Data {
        try MeetingFixtures.data(path)
    }
}

func library(_ roots: URL..., zone: TimeZone = TimeZone(secondsFromGMT: 0)!) -> MeetingLibrary {
    MeetingLibrary(roots: roots.map { MeetingsRoot(url: $0) }, timeZone: zone)
}
